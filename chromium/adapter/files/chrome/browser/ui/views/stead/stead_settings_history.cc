// Copyright 2026 The Stead Authors
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

// History: the pages visited, newest first, searched and removed from the
// window. A query's results come as a "history" event, with favicons:
//   {text, append, more, entries: [{url, title, time, icon?}]}
// where time is milliseconds since 1970 and icon a base64 PNG. "append"
// marks the next page of a query the window already shows. Deletions made
// anywhere send "history_changed", so the window asks again.

#include <map>
#include <memory>
#include <string>
#include <utility>
#include <vector>

#include "base/barrier_closure.h"
#include "base/base64.h"
#include "base/functional/bind.h"
#include "base/memory/raw_ptr.h"
#include "base/memory/weak_ptr.h"
#include "base/scoped_observation.h"
#include "base/strings/utf_string_conversions.h"
#include "base/task/cancelable_task_tracker.h"
#include "base/time/time.h"
#include "chrome/browser/favicon/favicon_service_factory.h"
#include "chrome/browser/history/history_service_factory.h"
#include "chrome/browser/profiles/profile.h"
#include "chrome/browser/ui/views/stead/stead_settings_section.h"
#include "components/favicon/core/favicon_service.h"
#include "components/history/core/browser/history_service.h"
#include "components/history/core/browser/history_service_observer.h"
#include "components/history/core/browser/history_types.h"
#include "components/keyed_service/core/service_access_type.h"
#include "url/gurl.h"

namespace stead::settings {

namespace {

// Rows a query brings at a time.
constexpr int kPage = 120;

class History : public Section, public history::HistoryServiceObserver {
 public:
  History(Profile* profile, base::RepeatingClosure changed, Emit emit)
      : Section(profile, std::move(changed), std::move(emit)),
        history_(HistoryServiceFactory::GetForProfile(
            profile, ServiceAccessType::EXPLICIT_ACCESS)),
        favicons_(FaviconServiceFactory::GetForProfile(
            profile, ServiceAccessType::EXPLICIT_ACCESS)) {
    if (history_) {
      observation_.Observe(history_);
    }
  }

  void Add(base::DictValue&) override {}

  bool Command(std::string_view name,
               const base::Value& value,
               base::DictValue& reply) override {
    if (name == "history_query" && value.is_dict()) {
      const std::string* text = value.GetDict().FindString("text");
      const std::optional<double> before = value.GetDict().FindDouble("before");
      Query(text ? *text : std::string(), before.value_or(0));
    } else if (name == "history_remove" && value.is_list()) {
      Remove(value.GetList(), reply);
    } else {
      return false;
    }
    return true;
  }

  // history::HistoryServiceObserver:
  void OnHistoryDeletions(history::HistoryService*,
                          const history::DeletionInfo&) override {
    if (removing_ > 0) {
      return;
    }
    emit().Run(base::DictValue().Set("event", "history_changed"));
  }

  void HistoryServiceBeingDeleted(history::HistoryService*) override {
    observation_.Reset();
    history_ = nullptr;
    favicons_ = nullptr;
    tracker_.TryCancelAll();
  }

 private:
  struct Entry {
    GURL url;
    std::u16string title;
    base::Time time;
    std::string icon;
  };

  // `before` continues a query from the oldest row it showed.
  void Query(std::string text, double before) {
    if (!history_) {
      return;
    }
    // A newer query makes any still running moot.
    tracker_.TryCancelAll();
    weak_factory_.InvalidateWeakPtrs();
    history::QueryOptions options;
    options.max_count = kPage;
    options.duplicate_policy =
        history::QueryOptions::REMOVE_DUPLICATES_PER_DAY;
    if (before > 0) {
      options.end_time = base::Time::FromMillisecondsSinceUnixEpoch(before);
    }
    history_->QueryHistory(
        base::UTF8ToUTF16(text), options,
        base::BindOnce(&History::OnResults, weak_factory_.GetWeakPtr(),
                       std::move(text), before > 0),
        &tracker_);
  }

  void OnResults(std::string text,
                 bool append,
                 history::QueryResults results) {
    auto entries = std::make_shared<std::vector<Entry>>();
    for (const history::URLResult& result : results) {
      entries->push_back(
          {result.url(), result.title(), result.visit_time(), {}});
    }
    const bool more = results.has_more_results();
    auto done = base::BindOnce(&History::Send, weak_factory_.GetWeakPtr(),
                               std::move(text), append, more, entries);
    if (!favicons_ || entries->empty()) {
      std::move(done).Run();
      return;
    }
    // One icon a host: the rows of a site share it.
    auto hosts = std::make_shared<std::map<std::string, std::string>>();
    std::map<std::string, GURL> wanted;
    for (const Entry& entry : *entries) {
      wanted.emplace(std::string(entry.url.host()), entry.url);
    }
    base::RepeatingClosure barrier = base::BarrierClosure(
        wanted.size(),
        base::BindOnce(
            [](std::shared_ptr<std::vector<Entry>> entries,
               std::shared_ptr<std::map<std::string, std::string>> hosts,
               base::OnceClosure done) {
              for (Entry& entry : *entries) {
                auto it = hosts->find(std::string(entry.url.host()));
                if (it != hosts->end()) {
                  entry.icon = it->second;
                }
              }
              std::move(done).Run();
            },
            entries, hosts, std::move(done)));
    for (const auto& [host, url] : wanted) {
      favicons_->GetRawFaviconForPageURL(
          url, {favicon_base::IconType::kFavicon}, 32,
          /*fallback_to_host=*/true,
          base::BindOnce(
              [](std::shared_ptr<std::map<std::string, std::string>> hosts,
                 std::string host, base::RepeatingClosure barrier,
                 const favicon_base::FaviconRawBitmapResult& result) {
                if (result.is_valid()) {
                  (*hosts)[host] = base::Base64Encode(*result.bitmap_data);
                }
                barrier.Run();
              },
              hosts, host, barrier),
          &tracker_);
    }
  }

  void Send(std::string text,
            bool append,
            bool more,
            std::shared_ptr<std::vector<Entry>> entries) {
    base::ListValue list;
    for (const Entry& entry : *entries) {
      base::DictValue item = base::DictValue()
                                 .Set("url", entry.url.spec())
                                 .Set("title", entry.title)
                                 .Set("time", entry.time.InMillisecondsFSinceUnixEpoch());
      if (!entry.icon.empty()) {
        item.Set("icon", entry.icon);
      }
      list.Append(std::move(item));
    }
    emit().Run(base::DictValue()
                   .Set("event", "history")
                   .Set("text", std::move(text))
                   .Set("append", append)
                   .Set("more", more)
                   .Set("entries", std::move(list)));
  }

  // [{url, time}]: each page's visits on that row's day, as the row stands
  // for them all.
  void Remove(const base::ListValue& rows, base::DictValue& reply) {
    if (!history_) {
      Fail(reply, "History isn’t available.");
      return;
    }
    std::vector<history::ExpireHistoryArgs> expire;
    for (const base::Value& row : rows) {
      if (!row.is_dict()) {
        continue;
      }
      const std::string* url = row.GetDict().FindString("url");
      const std::optional<double> time = row.GetDict().FindDouble("time");
      if (!url || !time) {
        continue;
      }
      history::ExpireHistoryArgs args;
      args.urls.insert(GURL(*url));
      args.SetTimeRangeForOneDay(
          base::Time::FromMillisecondsSinceUnixEpoch(*time));
      expire.push_back(std::move(args));
    }
    if (expire.empty()) {
      return;
    }
    // The window has taken the rows away; its own deletions need no
    // second look.
    ++removing_;
    history_->ExpireHistory(
        expire,
        base::BindOnce(
            [](base::WeakPtr<History> self) {
              if (self) {
                --self->removing_;
              }
            },
            removal_factory_.GetWeakPtr()),
        &removal_tracker_);
  }

  raw_ptr<history::HistoryService> history_;
  raw_ptr<favicon::FaviconService> favicons_;
  base::ScopedObservation<history::HistoryService,
                          history::HistoryServiceObserver>
      observation_{this};
  base::CancelableTaskTracker tracker_;
  base::CancelableTaskTracker removal_tracker_;
  int removing_ = 0;
  base::WeakPtrFactory<History> weak_factory_{this};
  base::WeakPtrFactory<History> removal_factory_{this};
};

}  // namespace

std::unique_ptr<Section> MakeHistory(Profile* profile,
                                     base::RepeatingClosure changed,
                                     Section::Emit emit) {
  return std::make_unique<History>(profile, std::move(changed),
                                   std::move(emit));
}

}  // namespace stead::settings
