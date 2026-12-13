// Copyright 2026 The Stead Authors
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

// Search: the default engine, suggestions, and every search engine and site
// search shortcut, which the window can add, edit, turn on or off and remove.

#include <algorithm>
#include <map>
#include <string>
#include <utility>
#include <vector>

#include "base/base64.h"
#include "base/memory/weak_ptr.h"
#include "base/scoped_observation.h"
#include "base/strings/string_number_conversions.h"
#include "base/strings/string_util.h"
#include "base/strings/utf_string_conversions.h"
#include "base/task/cancelable_task_tracker.h"
#include "chrome/browser/favicon/favicon_service_factory.h"
#include "chrome/browser/profiles/profile.h"
#include "chrome/browser/search_engines/template_url_service_factory.h"
#include "chrome/browser/ui/search_engines/edit_search_engine_controller.h"
#include "chrome/browser/ui/search_engines/keyword_editor_controller.h"
#include "chrome/browser/ui/views/stead/stead_settings_section.h"
#include "chrome/common/pref_names.h"
#include "components/favicon/core/favicon_service.h"
#include "components/keyed_service/core/service_access_type.h"
#include "components/search_engines/choice_made_location.h"
#include "components/search_engines/template_url.h"
#include "components/search_engines/template_url_service.h"
#include "components/search_engines/template_url_service_observer.h"
#include "components/search_engines/util.h"
#include "url/gurl.h"

namespace stead::settings {

namespace {

constexpr BooleanPref kBooleans[] = {
    {"suggest", prefs::kSearchSuggestEnabled},
};

class Search : public Section, public TemplateURLServiceObserver {
 public:
  Search(Profile* profile, base::RepeatingClosure changed, Emit emit)
      : Section(profile, std::move(changed), std::move(emit)),
        service_(TemplateURLServiceFactory::GetForProfile(profile)),
        favicons_(FaviconServiceFactory::GetForProfile(
            profile, ServiceAccessType::EXPLICIT_ACCESS)) {
    Watch({prefs::kSearchSuggestEnabled});
    if (service_) {
      observation_.Observe(service_);
      service_->Load();
    }
  }

  // TemplateURLServiceObserver:
  void OnTemplateURLServiceChanged() override { changed().Run(); }
  void OnTemplateURLServiceShuttingDown() override {
    observation_.Reset();
    service_ = nullptr;
  }

  void Add(base::DictValue& out) override {
    AddBooleans(prefs(), kBooleans, out);
    base::ListValue engines;
    std::vector<const TemplateURL*> sites;
    std::string selected;
    if (service_ && service_->loaded()) {
      KeywordEditorController editor(profile());
      if (const TemplateURL* chosen = service_->GetDefaultSearchProvider()) {
        selected = Id(*chosen);
      }
      out.Set("engine_managed", service_->is_default_search_managed());
      for (const TemplateURL* engine : service_->GetTemplateURLs()) {
        if (engine->type() != TemplateURL::NORMAL ||
            engine->starter_pack_id() !=
                template_url_starter_pack_data::StarterPackId::kNone) {
          continue;
        }
        if (service_->ShowInDefaultList(engine)) {
          engines.Append(Engine(*engine, editor));
        } else if (!engine->keyword().empty()) {
          sites.push_back(engine);
        }
      }
      // Most used first, as the command bar ranks them.
      std::ranges::stable_sort(
          sites, [](const TemplateURL* a, const TemplateURL* b) {
            return std::pair(a->usage_count(), a->last_visited()) >
                   std::pair(b->usage_count(), b->last_visited());
          });
      base::ListValue site_search;
      for (const TemplateURL* site : sites) {
        site_search.Append(Engine(*site, editor));
      }
      out.Set("site_search", std::move(site_search));
    }
    out.Set("engine", selected);
    out.Set("engines", std::move(engines));
  }

  bool Set(std::string_view key, const base::Value& value) override {
    if (SetBoolean(prefs(), kBooleans, key, value)) {
      return true;
    }
    if (key != "engine") {
      return false;
    }
    if (TemplateURL* engine = Find(value)) {
      KeywordEditorController editor(profile());
      if (editor.CanMakeDefault(engine)) {
        editor.MakeDefaultTemplateURL(
            engine->id(), search_engines::ChoiceMadeLocation::kSearchEngineSettings);
      }
    }
    return true;
  }

  bool Command(std::string_view name,
               const base::Value& value,
               base::DictValue& reply) override {
    if (!service_ || !service_->loaded()) {
      if (name.starts_with("engine_")) {
        Fail(reply, "Search engines are still loading.");
        return true;
      }
      return false;
    }
    KeywordEditorController editor(profile());
    if (name == "engine_add" || name == "engine_edit") {
      const base::DictValue* fields = value.GetIfDict();
      if (!fields) {
        Fail(reply, "Missing fields.");
        return true;
      }
      TemplateURL* engine = nullptr;
      if (name == "engine_edit") {
        engine = Find(fields->Find("id"));
        if (!engine || !editor.CanEdit(engine)) {
          Fail(reply, "This search engine can’t be changed.");
          return true;
        }
      }
      const std::u16string title = Field(*fields, "name");
      const std::u16string keyword = Field(*fields, "keyword");
      const std::string url = base::UTF16ToUTF8(Field(*fields, "url"));
      // Validates as Chromium's own editor does, ignoring the entry itself.
      EditSearchEngineController check(engine, nullptr, profile());
      if (!check.IsTitleValid(title)) {
        Fail(reply, "Give it a name.");
      } else if (!check.IsKeywordValid(keyword)) {
        Fail(reply, keyword.empty()
                        ? "Give it a shortcut."
                        : "Another search engine already uses that shortcut.");
      } else if (!check.IsURLValid(url)) {
        Fail(reply, "Use a web address with %s where your search goes.");
      } else {
        const std::string fixed =
            GetFixedUpSearchEngineUrl(url, service_->search_terms_data());
        if (engine) {
          editor.ModifyTemplateURL(engine, title, keyword, fixed,
                                   engine->suggestions_url());
        } else {
          editor.AddTemplateURL(title, keyword, fixed, std::string());
        }
      }
    } else if (name == "engine_remove") {
      TemplateURL* engine = Find(value);
      if (!engine || !editor.CanRemove(engine)) {
        Fail(reply, "This search engine can’t be removed.");
      } else {
        editor.RemoveTemplateURL(engine->id());
      }
    } else if (name == "engine_active") {
      const base::DictValue* fields = value.GetIfDict();
      TemplateURL* engine = fields ? Find(fields->Find("id")) : nullptr;
      const std::optional<bool> active =
          fields ? fields->FindBool("active") : std::nullopt;
      if (!engine || !active) {
        Fail(reply, "Missing fields.");
      } else if (*active ? editor.CanActivate(engine)
                         : editor.CanDeactivate(engine)) {
        editor.SetIsActiveTemplateURL(engine->id(), *active);
      }
    } else {
      return false;
    }
    return true;
  }

 private:
  static std::string Id(const TemplateURL& engine) {
    return base::NumberToString(engine.id().value());
  }

  static std::u16string Field(const base::DictValue& fields,
                              std::string_view key) {
    const std::string* text = fields.FindString(key);
    return text ? base::CollapseWhitespace(base::UTF8ToUTF16(*text), true)
                : std::u16string();
  }

  base::DictValue Engine(const TemplateURL& engine,
                         KeywordEditorController& editor) {
    const std::u16string url =
        engine.url_ref().DisplayURL(service_->search_terms_data());
    base::DictValue item;
    // The site's icon, if Stead has been there. Asked for once; it comes back
    // as a change.
    const GURL page(base::UTF16ToUTF8(url));
    const std::string host(page.host());
    if (auto it = icons_.find(host); it != icons_.end()) {
      if (!it->second.empty()) {
        item.Set("icon", it->second);
      }
    } else if (favicons_ && !host.empty()) {
      icons_[host];
      favicons_->GetRawFaviconForPageURL(
          page, {favicon_base::IconType::kFavicon}, 32,
          /*fallback_to_host=*/true,
          base::BindOnce(&Search::OnIcon, weak_factory_.GetWeakPtr(), host),
          &tracker_);
    }
    return std::move(item)
        .Set("id", Id(engine))
        .Set("name", engine.short_name())
        .Set("keyword", engine.keyword())
        .Set("url", url)
        .Set("active", engine.CanBeUsedForKeywordMatching())
        .Set("can_edit", editor.CanEdit(&engine))
        .Set("can_remove", editor.CanRemove(&engine))
        .Set("can_default", editor.CanMakeDefault(&engine));
  }

  TemplateURL* Find(const base::Value* id) {
    if (!id || !id->is_string() || !service_) {
      return nullptr;
    }
    int64_t number = 0;
    if (!base::StringToInt64(id->GetString(), &number)) {
      return nullptr;
    }
    return service_->GetTemplateURLForId(TemplateURLID(number));
  }

  TemplateURL* Find(const base::Value& id) { return Find(&id); }

  void OnIcon(std::string host,
              const favicon_base::FaviconRawBitmapResult& result) {
    if (result.is_valid()) {
      icons_[host] = base::Base64Encode(*result.bitmap_data);
      changed().Run();
    }
  }

  raw_ptr<TemplateURLService> service_;
  base::ScopedObservation<TemplateURLService, TemplateURLServiceObserver>
      observation_{this};
  raw_ptr<favicon::FaviconService> favicons_;
  base::CancelableTaskTracker tracker_;
  // By host; empty while asked for, or when the site has none.
  std::map<std::string, std::string> icons_;
  base::WeakPtrFactory<Search> weak_factory_{this};
};

}  // namespace

std::unique_ptr<Section> MakeSearch(Profile* profile,
                                    base::RepeatingClosure changed,
                                    Section::Emit emit) {
  return std::make_unique<Search>(profile, std::move(changed),
                                  std::move(emit));
}

}  // namespace stead::settings
