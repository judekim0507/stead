// Copyright 2026 The Stead Authors
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

// Bookmarks: browsing the folders, searching, opening, editing, adding and
// removing, in place of chrome://bookmarks. The window asks for a folder's
// contents ("bookmarks_list"), as a whole tree would be large; changes,
// favicons included, send "bookmarks_changed" so it asks again.
//
// A listed item: {id, title, url?, folder, count?, icon?}, ids as strings
// and icon a base64 PNG once Chromium has it.

#include <map>
#include <memory>
#include <string>
#include <utility>
#include <vector>

#include "base/base64.h"
#include "base/functional/bind.h"
#include "base/location.h"
#include "base/memory/raw_ptr.h"
#include "base/memory/ref_counted_memory.h"
#include "base/memory/weak_ptr.h"
#include "base/scoped_observation.h"
#include "base/strings/string_number_conversions.h"
#include "base/strings/utf_string_conversions.h"
#include "base/task/single_thread_task_runner.h"
#include "base/files/file_path.h"
#include "base/task/bind_post_task.h"
#include "base/task/cancelable_task_tracker.h"
#include "chrome/browser/bookmarks/bookmark_html_writer.h"
#include "chrome/browser/bookmarks/bookmark_model_factory.h"
#include "chrome/browser/favicon/favicon_service_factory.h"
#include "chrome/browser/profiles/profile.h"
#include "chrome/browser/ui/views/stead/stead_settings_section.h"
#include "components/bookmarks/browser/base_bookmark_model_observer.h"
#include "components/bookmarks/browser/bookmark_model.h"
#include "components/bookmarks/browser/bookmark_node.h"
#include "components/bookmarks/browser/bookmark_utils.h"
#include "components/bookmarks/common/bookmark_metrics.h"
#include "components/favicon/core/favicon_service.h"
#include "components/keyed_service/core/service_access_type.h"
#include "components/url_formatter/url_fixer.h"
#include "ui/gfx/image/image.h"
#include "url/gurl.h"

namespace stead::settings {

namespace {

using bookmarks::BookmarkModel;
using bookmarks::BookmarkNode;
using bookmarks::metrics::BookmarkEditSource;

constexpr size_t kFound = 200;

class Bookmarks : public Section, public bookmarks::BaseBookmarkModelObserver {
 public:
  Bookmarks(Profile* profile, base::RepeatingClosure changed, Emit emit)
      : Section(profile, std::move(changed), std::move(emit)),
        model_(BookmarkModelFactory::GetForBrowserContext(profile)),
        favicons_(FaviconServiceFactory::GetForProfile(
            profile, ServiceAccessType::EXPLICIT_ACCESS)) {
    if (model_) {
      observation_.Observe(model_);
    }
  }

  void Add(base::DictValue&) override {}

  bool Command(std::string_view name,
               const base::Value& value,
               base::DictValue& reply) override {
    if (!name.starts_with("bookmark")) {
      return false;
    }
    if (!model_ || !model_->loaded()) {
      reply.Set("loaded", false);
      if (name != "bookmarks_list") {
        Fail(reply, "Bookmarks are still loading.");
      }
      return true;
    }
    const base::DictValue* args = value.GetIfDict();
    if (name == "bookmarks_list") {
      List(args, reply);
    } else if (name == "bookmark_edit" && args) {
      Edit(*args, reply);
    } else if (name == "bookmark_remove" && value.is_string()) {
      if (const BookmarkNode* node = Node(value.GetString());
          node && !node->is_permanent_node()) {
        model_->Remove(node, BookmarkEditSource::kUser, FROM_HERE);
      } else {
        Fail(reply, "That bookmark is gone.");
      }
    } else if (name == "bookmark_add" && args) {
      AddNode(*args, reply);
    } else if (name == "bookmark_folders") {
      base::ListValue folders;
      for (const BookmarkNode* top : Tops()) {
        Folders(top, 0, folders);
      }
      reply.Set("folders", std::move(folders));
    } else if (name == "bookmark_move" && args) {
      Move(*args, reply);
    } else if (name == "bookmarks_export" && value.is_string()) {
      bookmark_html_writer::WriteBookmarks(
          profile(), base::FilePath::FromUTF8Unsafe(value.GetString()),
          base::BindPostTaskToCurrentDefault(base::BindOnce(
              [](base::WeakPtr<Bookmarks> self,
                 bookmark_html_writer::Result result) {
                if (self) {
                  self->emit().Run(
                      base::DictValue()
                          .Set("event", "bookmarks_exported")
                          .Set("ok", result ==
                                         bookmark_html_writer::Result::kSuccess));
                }
              },
              weak_factory_.GetWeakPtr())));
    } else {
      return false;
    }
    return true;
  }

  // bookmarks::BaseBookmarkModelObserver:
  void BookmarkModelChanged() override { Changed(); }

 private:
  // A burst of changes, like favicons arriving, sends one event.
  void Changed() {
    if (pending_) {
      return;
    }
    pending_ = true;
    base::SingleThreadTaskRunner::GetCurrentDefault()->PostDelayedTask(
        FROM_HERE,
        base::BindOnce(
            [](base::WeakPtr<Bookmarks> self) {
              if (!self) {
                return;
              }
              self->pending_ = false;
              self->emit().Run(
                  base::DictValue().Set("event", "bookmarks_changed"));
            },
            weak_factory_.GetWeakPtr()),
        base::Milliseconds(150));
  }

  // The top folders shown: the bar, Other Bookmarks, and Mobile once a
  // phone has filled it.
  std::vector<const BookmarkNode*> Tops() {
    std::vector<const BookmarkNode*> tops = {model_->bookmark_bar_node(),
                                             model_->other_node()};
    if (!model_->mobile_node()->children().empty()) {
      tops.push_back(model_->mobile_node());
    }
    return tops;
  }

  void Folders(const BookmarkNode* folder, int depth, base::ListValue& out) {
    out.Append(base::DictValue()
                   .Set("id", base::NumberToString(folder->id()))
                   .Set("title", folder->GetTitle())
                   .Set("depth", depth));
    for (const auto& child : folder->children()) {
      if (child->is_folder()) {
        Folders(child.get(), depth + 1, out);
      }
    }
  }

  // {id, parent}: to the end of another folder, never into itself.
  void Move(const base::DictValue& args, base::DictValue& reply) {
    const std::string* id = args.FindString("id");
    const std::string* parent_id = args.FindString("parent");
    const BookmarkNode* node = id ? Node(*id) : nullptr;
    const BookmarkNode* parent = parent_id ? Node(*parent_id) : nullptr;
    if (!node || !parent || node->is_permanent_node() || !parent->is_folder() ||
        parent->is_root() || parent->HasAncestor(node)) {
      Fail(reply, "It can’t go there.");
      return;
    }
    if (node->parent() != parent) {
      model_->Move(node, parent, parent->children().size());
    }
  }

  const BookmarkNode* Node(const std::string& id) {
    int64_t number = 0;
    if (!base::StringToInt64(id, &number)) {
      return nullptr;
    }
    return bookmarks::GetBookmarkNodeByID(model_, number);
  }

  base::DictValue Item(const BookmarkNode* node) {
    base::DictValue item = base::DictValue()
                               .Set("id", base::NumberToString(node->id()))
                               .Set("title", node->GetTitle())
                               .Set("folder", node->is_folder());
    if (node->is_folder()) {
      item.Set("count", static_cast<int>(node->children().size()));
      return item;
    }
    item.Set("url", node->url().spec());
    // A site's icon, from any page of it: bookmarks are often of pages
    // never visited themselves. Asked for once; it comes back as a change.
    const std::string host(node->url().host());
    if (auto it = icons_.find(host); it != icons_.end()) {
      if (!it->second.empty()) {
        item.Set("icon", it->second);
      }
    } else if (favicons_ && !host.empty()) {
      icons_[host];
      favicons_->GetRawFaviconForPageURL(
          node->url(), {favicon_base::IconType::kFavicon}, 32,
          /*fallback_to_host=*/true,
          base::BindOnce(&Bookmarks::OnIcon, weak_factory_.GetWeakPtr(), host),
          &tracker_);
    }
    return item;
  }

  void OnIcon(std::string host,
              const favicon_base::FaviconRawBitmapResult& result) {
    if (result.is_valid()) {
      icons_[host] = base::Base64Encode(*result.bitmap_data);
      Changed();
    }
  }

  // {folder?, query?}: a folder's contents, the top folders when none is
  // given, or what matches the query anywhere.
  void List(const base::DictValue* args, base::DictValue& reply) {
    const std::string* query = args ? args->FindString("query") : nullptr;
    const std::string* folder = args ? args->FindString("folder") : nullptr;
    base::ListValue items;
    base::ListValue path;
    if (query && !query->empty()) {
      bookmarks::QueryFields fields;
      fields.word_phrase_query =
          std::make_unique<std::u16string>(base::UTF8ToUTF16(*query));
      for (const BookmarkNode* node :
           bookmarks::GetBookmarksMatchingProperties(model_, fields, kFound)) {
        items.Append(Item(node));
      }
    } else if (const BookmarkNode* node = folder ? Node(*folder) : nullptr;
               node && node->is_folder()) {
      for (const auto& child : node->children()) {
        items.Append(Item(child.get()));
      }
      std::vector<const BookmarkNode*> chain;
      for (const BookmarkNode* at = node; at && !at->is_root();
           at = at->parent()) {
        chain.insert(chain.begin(), at);
      }
      for (const BookmarkNode* at : chain) {
        path.Append(base::DictValue()
                        .Set("id", base::NumberToString(at->id()))
                        .Set("title", at->GetTitle()));
      }
    } else {
      for (const BookmarkNode* top : Tops()) {
        items.Append(Item(top));
      }
    }
    reply.Set("loaded", true);
    reply.Set("items", std::move(items));
    reply.Set("path", std::move(path));
  }

  // {id, title, url?}
  void Edit(const base::DictValue& args, base::DictValue& reply) {
    const std::string* id = args.FindString("id");
    const std::string* title = args.FindString("title");
    const std::string* url = args.FindString("url");
    const BookmarkNode* node = id ? Node(*id) : nullptr;
    if (!node || node->is_permanent_node() || !title) {
      Fail(reply, "That bookmark is gone.");
      return;
    }
    if (node->is_url()) {
      const GURL fixed = url ? url_formatter::FixupURL(*url, std::string())
                             : GURL();
      if (!fixed.is_valid()) {
        Fail(reply, "That isn’t a web address.");
        return;
      }
      if (fixed != node->url()) {
        model_->SetURL(node, fixed, BookmarkEditSource::kUser);
      }
    }
    model_->SetTitle(node, base::UTF8ToUTF16(*title),
                     BookmarkEditSource::kUser);
  }

  // {parent, title, url?}: a bookmark at the end of the folder, or a new
  // folder when there's no url.
  void AddNode(const base::DictValue& args, base::DictValue& reply) {
    const std::string* parent_id = args.FindString("parent");
    const std::string* title = args.FindString("title");
    const std::string* url = args.FindString("url");
    const BookmarkNode* parent =
        parent_id ? Node(*parent_id) : model_->other_node();
    if (!parent || !parent->is_folder() || parent->is_root() || !title) {
      Fail(reply, "Choose a folder first.");
      return;
    }
    const size_t index = parent->children().size();
    const BookmarkNode* added = nullptr;
    if (url) {
      const GURL fixed = url_formatter::FixupURL(*url, std::string());
      if (!fixed.is_valid()) {
        Fail(reply, "That isn’t a web address.");
        return;
      }
      added = model_->AddNewURL(parent, index, base::UTF8ToUTF16(*title),
                                fixed);
    } else {
      added = model_->AddFolder(parent, index, base::UTF8ToUTF16(*title));
    }
    if (added) {
      reply.Set("id", base::NumberToString(added->id()));
    }
  }

  raw_ptr<BookmarkModel> model_;
  raw_ptr<favicon::FaviconService> favicons_;
  base::CancelableTaskTracker tracker_;
  // By host; empty while asked for or when the site has none.
  std::map<std::string, std::string> icons_;
  base::ScopedObservation<BookmarkModel, bookmarks::BookmarkModelObserver>
      observation_{this};
  bool pending_ = false;
  base::WeakPtrFactory<Bookmarks> weak_factory_{this};
};

}  // namespace

std::unique_ptr<Section> MakeBookmarks(Profile* profile,
                                       base::RepeatingClosure changed,
                                       Section::Emit emit) {
  return std::make_unique<Bookmarks>(profile, std::move(changed),
                                     std::move(emit));
}

}  // namespace stead::settings
