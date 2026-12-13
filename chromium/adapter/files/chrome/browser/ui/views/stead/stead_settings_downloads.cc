// Copyright 2026 The Stead Authors
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

// Downloads: what this profile downloaded, newest first, with progress
// while it runs, and opening, showing, pausing, resuming, cancelling and
// removing each. The snapshot's "downloads" lists them:
//   {id, name, path, url, state, received, total, speed, paused, removed,
//    resumable, dangerous, started}
// where state is "running", "done", "cancelled" or "failed", sizes are
// bytes and started is milliseconds since 1970.

#include <algorithm>
#include <memory>
#include <string>
#include <utility>
#include <vector>

#include "chrome/browser/platform_util.h"
#include "chrome/browser/profiles/profile.h"
#include "chrome/browser/ui/views/stead/stead_settings_section.h"
#include "components/download/content/public/all_download_item_notifier.h"
#include "components/download/public/common/download_item.h"
#include "content/public/browser/download_manager.h"

namespace stead::settings {

namespace {

using download::DownloadItem;

// The newest this many: older ones stay in Chromium's history.
constexpr size_t kShown = 200;

std::string_view State(const DownloadItem& item) {
  switch (item.GetState()) {
    case DownloadItem::IN_PROGRESS:
      return "running";
    case DownloadItem::COMPLETE:
      return "done";
    case DownloadItem::CANCELLED:
      return "cancelled";
    default:
      return "failed";
  }
}

class Downloads : public Section,
                  public download::AllDownloadItemNotifier::Observer {
 public:
  Downloads(Profile* profile, base::RepeatingClosure changed, Emit emit)
      : Section(profile, std::move(changed), std::move(emit)),
        notifier_(profile->GetDownloadManager(), this) {}

  void Add(base::DictValue& out) override {
    base::ListValue list;
    for (DownloadItem* item : Items()) {
      const bool waiting = item->IsDangerous() || item->IsInsecure();
      list.Append(
          base::DictValue()
              .Set("id", item->GetGuid())
              .Set("name", item->GetFileNameToReportUser().AsUTF8Unsafe())
              .Set("path", item->GetTargetFilePath().AsUTF8Unsafe())
              .Set("url", item->GetURL().spec())
              .Set("state", State(*item))
              .Set("received", static_cast<double>(item->GetReceivedBytes()))
              .Set("total", static_cast<double>(item->GetTotalBytes()))
              .Set("speed", static_cast<double>(item->CurrentSpeed()))
              .Set("paused", item->IsPaused())
              .Set("removed", item->GetFileExternallyRemoved())
              .Set("resumable", item->CanResume())
              .Set("dangerous", waiting &&
                                    item->GetState() == DownloadItem::IN_PROGRESS)
              .Set("started",
                   item->GetStartTime().InMillisecondsFSinceUnixEpoch()));
    }
    out.Set("downloads", std::move(list));
  }

  bool Command(std::string_view name,
               const base::Value& value,
               base::DictValue& reply) override {
    if (name == "downloads_clear") {
      for (DownloadItem* item : Items()) {
        if (item->IsDone()) {
          item->Remove();
        }
      }
      return true;
    }
    if (!name.starts_with("download_")) {
      return false;
    }
    DownloadItem* item = nullptr;
    if (value.is_string()) {
      if (content::DownloadManager* manager = notifier_.GetManager()) {
        item = manager->GetDownloadByGuid(value.GetString());
      }
    }
    if (!item) {
      Fail(reply, "That download is gone.");
      return true;
    }
    if (name == "download_open") {
      if (item->GetState() == DownloadItem::COMPLETE &&
          !item->GetFileExternallyRemoved()) {
        item->OpenDownload();
      }
    } else if (name == "download_show") {
      platform_util::ShowItemInFolder(profile(), item->GetTargetFilePath());
    } else if (name == "download_pause") {
      item->Pause();
    } else if (name == "download_resume") {
      item->Resume(/*user_resume=*/true);
    } else if (name == "download_cancel") {
      item->Cancel(/*user_cancel=*/true);
    } else if (name == "download_remove") {
      // Running ones stop first: removing only forgets them.
      if (!item->IsDone()) {
        item->Cancel(/*user_cancel=*/true);
      }
      item->Remove();
    } else if (name == "download_keep") {
      if (item->IsInsecure()) {
        item->ValidateInsecureDownload();
      } else if (item->IsDangerous()) {
        item->ValidateDangerousDownload();
      }
    } else {
      Fail(reply, "Stead can’t do that to a download.");
    }
    return true;
  }

  // download::AllDownloadItemNotifier::Observer:
  void OnDownloadCreated(content::DownloadManager*, DownloadItem*) override {
    changed().Run();
  }
  void OnDownloadUpdated(content::DownloadManager*, DownloadItem*) override {
    changed().Run();
  }
  void OnDownloadRemoved(content::DownloadManager*, DownloadItem*) override {
    changed().Run();
  }

 private:
  // Newest first; not the ones Chromium makes for itself.
  std::vector<DownloadItem*> Items() {
    std::vector<DownloadItem*> items;
    content::DownloadManager* manager = notifier_.GetManager();
    if (!manager) {
      return items;
    }
    content::DownloadManager::DownloadVector all;
    manager->GetAllDownloads(&all);
    for (DownloadItem* item : all) {
      if (!item->IsTemporary() && !item->IsTransient() &&
          !item->GetFileNameToReportUser().empty()) {
        items.push_back(item);
      }
    }
    std::ranges::sort(items, [](DownloadItem* a, DownloadItem* b) {
      return a->GetStartTime() > b->GetStartTime();
    });
    if (items.size() > kShown) {
      items.resize(kShown);
    }
    return items;
  }

  download::AllDownloadItemNotifier notifier_;
};

}  // namespace

std::unique_ptr<Section> MakeDownloads(Profile* profile,
                                       base::RepeatingClosure changed,
                                       Section::Emit emit) {
  return std::make_unique<Downloads>(profile, std::move(changed),
                                     std::move(emit));
}

}  // namespace stead::settings
