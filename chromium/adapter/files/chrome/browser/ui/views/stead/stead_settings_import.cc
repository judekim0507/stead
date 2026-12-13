// Copyright 2026 The Stead Authors
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

// Import: bookmarks and history from other browsers. The window reads
// Chromium-based browsers (Chrome, Arc, Brave...) itself and hands over what
// it found; Firefox, Safari and bookmark files go through Chromium's own
// importer.

#include <algorithm>
#include <memory>
#include <optional>
#include <string>
#include <utility>
#include <vector>

#include "base/functional/bind.h"
#include "base/memory/raw_ptr.h"
#include "base/memory/scoped_refptr.h"
#include "base/strings/utf_string_conversions.h"
#include "base/time/time.h"
#include "chrome/browser/browser_process.h"
#include "chrome/browser/importer/external_process_importer_host.h"
#include "chrome/browser/importer/importer_list.h"
#include "chrome/browser/importer/importer_progress_observer.h"
#include "chrome/browser/importer/profile_writer.h"
#include "chrome/browser/profiles/profile.h"
#include "chrome/browser/ui/views/stead/stead_settings_section.h"
#include "components/history/core/browser/history_types.h"
#include "components/history/core/browser/url_row.h"
#include "components/user_data_importer/common/imported_bookmark_entry.h"
#include "components/user_data_importer/common/importer_data_types.h"
#include "url/gurl.h"

namespace stead::settings {

namespace {

namespace udi = user_data_importer;

struct Item {
  std::string_view key;
  udi::ImportItem item;
};

constexpr Item kItems[] = {
    {"bookmarks", udi::FAVORITES},
    {"history", udi::HISTORY},
    {"passwords", udi::PASSWORDS},
    {"search", udi::SEARCH_ENGINES},
    {"autofill", udi::AUTOFILL_FORM_DATA},
};

// Seconds since 1970, as the window sends times.
base::Time FromSeconds(const base::DictValue& dict, std::string_view key) {
  std::optional<double> seconds = dict.FindDouble(key);
  return seconds && *seconds > 0
             ? base::Time::FromSecondsSinceUnixEpoch(*seconds)
             : base::Time::Now();
}

std::u16string String16(const base::DictValue& dict, std::string_view key) {
  const std::string* value = dict.FindString(key);
  return base::UTF8ToUTF16(value ? *value : "");
}

class Import : public Section, public importer::ImporterProgressObserver {
 public:
  using Section::Section;

  ~Import() override {
    if (host_) {
      host_->set_observer(nullptr);
    }
  }

  void Add(base::DictValue& out) override {
    base::ListValue sources;
    if (list_ && detected_) {
      for (size_t i = 0; i < list_->count(); ++i) {
        const udi::SourceProfile& source = list_->GetSourceProfileAt(i);
        if (source.importer_type == udi::TYPE_BOOKMARKS_FILE) {
          continue;
        }
        base::ListValue items;
        for (const Item& item : kItems) {
          if (source.services_supported & item.item) {
            items.Append(item.key);
          }
        }
        sources.Append(
            base::DictValue()
                .Set("index", static_cast<int>(i))
                .Set("name", source.importer_name)
                .Set("profile", source.profile)
                .Set("items", std::move(items)));
      }
    }
    out.Set("import_detected", detected_);
    out.Set("import_sources", std::move(sources));
    out.Set("importing", host_ != nullptr);
  }

  bool Command(std::string_view name,
               const base::Value& value,
               base::DictValue& reply) override {
    if (name == "import_detect") {
      Detect();
    } else if (name == "import_start") {
      Start(value, reply);
    } else if (name == "import_file") {
      ImportFile(value, reply);
    } else if (name == "import_bookmarks") {
      ImportBookmarks(value, reply);
    } else if (name == "import_history") {
      ImportHistory(value, reply);
    } else {
      return false;
    }
    return true;
  }

 private:
  void Detect() {
    if (list_) {
      return;
    }
    list_ = std::make_unique<ImporterList>();
    list_->DetectSourceProfiles(g_browser_process->GetApplicationLocale(),
                                /*include_interactive_profiles=*/true,
                                base::BindOnce(&Import::Detected,
                                               base::Unretained(this)));
  }

  void Detected() {
    detected_ = true;
    changed().Run();
  }

  bool Busy(base::DictValue& reply) {
    if (host_) {
      Fail(reply, "Stead is still importing.");
      return true;
    }
    return false;
  }

  void Start(const base::Value& value, base::DictValue& reply) {
    const base::DictValue* dict = value.GetIfDict();
    std::optional<int> index = dict ? dict->FindInt("index") : std::nullopt;
    const base::ListValue* wanted = dict ? dict->FindList("items") : nullptr;
    if (!detected_ || !index || *index < 0 ||
        static_cast<size_t>(*index) >= list_->count() || !wanted) {
      Fail(reply, "That browser is gone.");
      return;
    }
    if (Busy(reply)) {
      return;
    }
    const udi::SourceProfile& source = list_->GetSourceProfileAt(*index);
    uint16_t items = udi::NONE;
    for (const base::Value& key : *wanted) {
      for (const Item& item : kItems) {
        if (key.is_string() && key.GetString() == item.key) {
          items |= item.item;
        }
      }
    }
    items &= source.services_supported;
    if (!items) {
      Fail(reply, "Choose something to import.");
      return;
    }
    Run(source, items);
  }

  void ImportFile(const base::Value& value, base::DictValue& reply) {
    if (!value.is_string() || value.GetString().empty()) {
      Fail(reply, "Choose a file.");
      return;
    }
    if (Busy(reply)) {
      return;
    }
    udi::SourceProfile source;
    source.importer_type = udi::TYPE_BOOKMARKS_FILE;
    source.source_path = base::FilePath(value.GetString());
    Run(source, udi::FAVORITES);
  }

  void Run(const udi::SourceProfile& source, uint16_t items) {
    succeeded_ = false;
    host_ = new ExternalProcessImporterHost();
    host_->set_observer(this);
    // Without a window to warn in, a running Firefox ends the import.
    host_->set_headless();
    host_->StartImportSettings(source, profile(), items,
                               new ProfileWriter(profile()));
    changed().Run();
  }

  // Bookmarks the window read from a Chromium-based browser. Each entry is
  // {title, url, path: [folders], folder, toolbar, added}.
  void ImportBookmarks(const base::Value& value, base::DictValue& reply) {
    const base::DictValue* dict = value.GetIfDict();
    const base::ListValue* list = dict ? dict->FindList("bookmarks") : nullptr;
    if (!list) {
      Fail(reply, "There were no bookmarks to import.");
      return;
    }
    auto writer = base::MakeRefCounted<ProfileWriter>(profile());
    if (!writer->BookmarkModelIsLoaded()) {
      Fail(reply, "Bookmarks are still loading. Try again in a moment.");
      return;
    }
    std::vector<udi::ImportedBookmarkEntry> entries;
    for (const base::Value& item : *list) {
      const base::DictValue* entry = item.GetIfDict();
      if (!entry) {
        continue;
      }
      udi::ImportedBookmarkEntry bookmark;
      bookmark.is_folder = entry->FindBool("folder").value_or(false);
      bookmark.in_toolbar = entry->FindBool("toolbar").value_or(false);
      bookmark.title = String16(*entry, "title");
      bookmark.creation_time = FromSeconds(*entry, "added");
      if (const base::ListValue* path = entry->FindList("path")) {
        for (const base::Value& folder : *path) {
          if (folder.is_string()) {
            bookmark.path.push_back(base::UTF8ToUTF16(folder.GetString()));
          }
        }
      }
      if (!bookmark.is_folder) {
        const std::string* url = entry->FindString("url");
        bookmark.url = GURL(url ? *url : "");
        if (!bookmark.url.is_valid()) {
          continue;
        }
      }
      entries.push_back(std::move(bookmark));
    }
    if (entries.empty()) {
      Fail(reply, "There were no bookmarks to import.");
      return;
    }
    writer->AddBookmarks(entries, u"Imported from " + String16(*dict, "from"));
    reply.Set("count", static_cast<int>(entries.size()));
  }

  // History the window read: {url, title, visits, typed, last}.
  void ImportHistory(const base::Value& value, base::DictValue& reply) {
    const base::DictValue* dict = value.GetIfDict();
    const base::ListValue* list = dict ? dict->FindList("pages") : nullptr;
    if (!list) {
      Fail(reply, "There was no history to import.");
      return;
    }
    // History keeps 90 days; older visits would be dropped as they land.
    const base::Time cutoff = base::Time::Now() - base::Days(90);
    history::URLRows rows;
    for (const base::Value& item : *list) {
      const base::DictValue* page = item.GetIfDict();
      const std::string* url = page ? page->FindString("url") : nullptr;
      GURL gurl(url ? *url : "");
      if (!gurl.is_valid() || !gurl.SchemeIsHTTPOrHTTPS()) {
        continue;
      }
      history::URLRow row(gurl);
      row.set_title(String16(*page, "title"));
      row.set_visit_count(std::max(1, page->FindInt("visits").value_or(1)));
      row.set_typed_count(page->FindInt("typed").value_or(0));
      row.set_last_visit(FromSeconds(*page, "last"));
      if (row.last_visit() < cutoff) {
        continue;
      }
      rows.push_back(std::move(row));
    }
    if (!rows.empty()) {
      base::MakeRefCounted<ProfileWriter>(profile())->AddHistoryPage(
          rows, history::SOURCE_OS_MIGRATION_IMPORTED);
    }
    reply.Set("count", static_cast<int>(rows.size()));
  }

  // importer::ImporterProgressObserver:
  void ImportStarted() override {}
  void ImportItemStarted(udi::ImportItem item) override {}
  void ImportItemEnded(udi::ImportItem item) override { succeeded_ = true; }
  void ImportEnded() override {
    // The host deletes itself after this.
    host_->set_observer(nullptr);
    host_ = nullptr;
    emit().Run(base::DictValue()
                   .Set("event", "imported")
                   .Set("ok", succeeded_));
    changed().Run();
  }

  std::unique_ptr<ImporterList> list_;
  bool detected_ = false;
  raw_ptr<ExternalProcessImporterHost> host_ = nullptr;
  bool succeeded_ = false;
};

}  // namespace

std::unique_ptr<Section> MakeImport(Profile* profile,
                                    base::RepeatingClosure changed,
                                    Section::Emit emit) {
  return std::make_unique<Import>(profile, std::move(changed),
                                  std::move(emit));
}

}  // namespace stead::settings
