// Copyright 2026 The Stead Authors
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

// Website data: what each site keeps on this Mac (cookies, storage, cache),
// grouped by site, and removing it. Read from disk only when the window
// asks, since it walks every store.

#include <algorithm>
#include <map>
#include <memory>
#include <string>
#include <utility>
#include <vector>

#include "base/barrier_closure.h"
#include "base/functional/bind.h"
#include "base/memory/weak_ptr.h"
#include "chrome/browser/browsing_data/chrome_browsing_data_model_delegate.h"
#include "chrome/browser/profiles/profile.h"
#include "chrome/browser/ui/views/stead/stead_settings_section.h"
#include "components/browsing_data/content/browsing_data_model.h"
#include "net/base/registry_controlled_domains/registry_controlled_domain.h"

namespace stead::settings {

namespace {

// "news.example.co.uk" and "example.co.uk" are one site.
std::string SiteFor(const std::string& host) {
  std::string site = net::registry_controlled_domains::GetDomainAndRegistry(
      host, net::registry_controlled_domains::INCLUDE_PRIVATE_REGISTRIES);
  return site.empty() ? host : site;
}

class SiteData : public Section {
 public:
  using Section::Section;

  void Add(base::DictValue& out) override {
    out.Set("site_data_state", loading_ ? "loading"
                               : model_ ? "ready"
                                        : "idle");
    base::ListValue list;
    for (const auto& [site, usage] : Usage()) {
      list.Append(base::DictValue()
                      .Set("site", site)
                      .Set("size", static_cast<double>(usage.size))
                      .Set("cookies", static_cast<int>(usage.cookies)));
    }
    out.Set("site_data", std::move(list));
  }

  bool Command(std::string_view name,
               const base::Value& value,
               base::DictValue& reply) override {
    if (name == "site_data_load") {
      Load();
    } else if (name == "site_data_remove" && value.is_string()) {
      Remove(value.GetString(), reply);
    } else if (name == "site_data_remove_all") {
      Remove(std::string(), reply);
    } else {
      return false;
    }
    return true;
  }

 private:
  struct SiteUsage {
    uint64_t size = 0;
    uint64_t cookies = 0;
  };

  // Biggest first.
  std::vector<std::pair<std::string, SiteUsage>> Usage() const {
    std::map<std::string, SiteUsage> by_site;
    if (model_) {
      for (const BrowsingDataModel::BrowsingDataEntryView& entry : *model_) {
        const std::string host =
            BrowsingDataModel::GetHost(entry.data_owner.get());
        if (host.empty()) {
          continue;
        }
        SiteUsage& usage = by_site[SiteFor(host)];
        usage.size += entry.data_details->storage_size;
        usage.cookies += entry.data_details->cookie_count;
      }
    }
    std::vector<std::pair<std::string, SiteUsage>> sorted(by_site.begin(),
                                                          by_site.end());
    std::ranges::stable_sort(sorted, [](const auto& a, const auto& b) {
      return a.second.size > b.second.size;
    });
    return sorted;
  }

  void Load() {
    if (loading_) {
      return;
    }
    loading_ = true;
    changed().Run();
    BrowsingDataModel::BuildFromDisk(
        profile(), ChromeBrowsingDataModelDelegate::CreateForProfile(profile()),
        base::BindOnce(&SiteData::Loaded, weak_factory_.GetWeakPtr()));
  }

  void Loaded(std::unique_ptr<BrowsingDataModel> model) {
    model_ = std::move(model);
    loading_ = false;
    changed().Run();
  }

  // Everything for `site`, or for every site when it is empty.
  void Remove(const std::string& site, base::DictValue& reply) {
    if (!model_ || loading_) {
      Fail(reply, "Website data is still loading.");
      return;
    }
    std::vector<BrowsingDataModel::DataOwner> owners;
    for (const BrowsingDataModel::BrowsingDataEntryView& entry : *model_) {
      const std::string host =
          BrowsingDataModel::GetHost(entry.data_owner.get());
      if ((site.empty() || SiteFor(host) == site) &&
          std::ranges::find(owners, entry.data_owner.get()) == owners.end()) {
        owners.push_back(entry.data_owner.get());
      }
    }
    if (owners.empty()) {
      return;
    }
    // The model drops the entries at once; the disk catches up after.
    base::RepeatingClosure done = base::BarrierClosure(
        owners.size(), base::BindOnce(&SiteData::Removed,
                                      weak_factory_.GetWeakPtr()));
    for (const BrowsingDataModel::DataOwner& owner : owners) {
      model_->RemoveBrowsingData(owner, done);
    }
    changed().Run();
  }

  void Removed() { changed().Run(); }

  std::unique_ptr<BrowsingDataModel> model_;
  bool loading_ = false;
  base::WeakPtrFactory<SiteData> weak_factory_{this};
};

}  // namespace

std::unique_ptr<Section> MakeSiteData(Profile* profile,
                                      base::RepeatingClosure changed,
                                      Section::Emit emit) {
  return std::make_unique<SiteData>(profile, std::move(changed),
                                    std::move(emit));
}

}  // namespace stead::settings
