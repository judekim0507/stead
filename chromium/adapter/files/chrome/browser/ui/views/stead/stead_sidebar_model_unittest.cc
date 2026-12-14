// Copyright 2026 The Stead Authors
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

#include "chrome/browser/ui/views/stead/stead_sidebar_model.h"

#include <limits>
#include <string>

#include "testing/gtest/include/gtest/gtest.h"
#include "url/gurl.h"

namespace stead {
namespace {

TEST(SteadSidebarModelTest, EmptySnapshot) {
  EXPECT_EQ(SnapshotToJson(WindowSnapshot()),
            R"({"tabs":[],"active":0,"can_go_back":false,)"
            R"("can_go_forward":false})");
}

TEST(SteadSidebarModelTest, SnapshotFields) {
  WindowSnapshot snapshot;
  snapshot.tabs.push_back({.id = 7,
                           .title = "A \"quoted\" title\n",
                           .url = "https://example.com/",
                           .pinned = true,
                           .loading = false});
  snapshot.tabs.push_back({.id = std::numeric_limits<uint64_t>::max(),
                           .title = "\xF0\x9F\x8C\x8A",
                           .url = "about:blank",
                           .pinned = false,
                           .loading = true});
  snapshot.active = 7;
  snapshot.can_go_back = true;
  EXPECT_EQ(
      SnapshotToJson(snapshot),
      R"({"tabs":[)"
      R"({"id":7,"title":"A \"quoted\" title\n","url":"https://example.com/",)"
      R"("pinned":true,"loading":false},)"
      R"({"id":18446744073709551615,"title":")"
      "\xF0\x9F\x8C\x8A"  // Non-ASCII stays raw UTF-8.
      R"(",)"
      R"("url":"about:blank","pinned":false,"loading":true}],)"
      R"("active":7,"can_go_back":true,"can_go_forward":false})");
}

TEST(SteadSidebarModelTest, SnapshotSpaces) {
  WindowSnapshot snapshot;
  snapshot.tabs.push_back({.id = 3, .title = "t", .url = "u", .space = "b"});
  snapshot.spaces.push_back({.id = "a", .name = "Personal", .color = ""});
  snapshot.spaces.push_back({.id = "b", .name = "Work", .color = "blue"});
  snapshot.space = "b";
  EXPECT_EQ(SnapshotToJson(snapshot),
            R"({"tabs":[{"id":3,"title":"t","url":"u","pinned":false,)"
            R"("loading":false,"space":"b"}],"active":0,"can_go_back":false,)"
            R"("can_go_forward":false,"spaces":[{"id":"a","name":"Personal",)"
            R"("color":""},{"id":"b","name":"Work","color":"blue"}],)"
            R"("space":"b"})");
  EXPECT_EQ(ParseActionType("space"), ActionType::kSpace);
  EXPECT_EQ(ParseActionType("space-new"), ActionType::kSpaceNew);
  EXPECT_EQ(ParseActionType("space-move"), ActionType::kSpaceMove);
  EXPECT_EQ(ParseActionType("space-menu"), ActionType::kSpaceMenu);
  EXPECT_EQ(ParseActionType("mute"), ActionType::kMute);
  EXPECT_EQ(ParseActionType("tab-menu"), ActionType::kTabMenu);
}

TEST(SteadSidebarModelTest, SnapshotReplacesInvalidUtf8AndCutsLongUrls) {
  WindowSnapshot snapshot;
  snapshot.tabs.push_back(
      {.id = 1,
       .title = "bad\xFF",
       .url = "https://e.com/" + std::string(kMaxSnapshotUrlLength, 'a')});
  const std::string json = SnapshotToJson(snapshot);
  // Invalid UTF-8 becomes U+FFFD, written as UTF-8.
  EXPECT_NE(json.find("\"title\":\"bad\xEF\xBF\xBD\""), std::string::npos);
  EXPECT_LT(json.size(), kMaxSnapshotUrlLength + 200);
}

TEST(SteadSidebarModelTest, ParseActionType) {
  EXPECT_EQ(ParseActionType("activate"), ActionType::kActivate);
  EXPECT_EQ(ParseActionType("close"), ActionType::kClose);
  EXPECT_EQ(ParseActionType("new"), ActionType::kNew);
  EXPECT_EQ(ParseActionType("omnibox"), ActionType::kOmnibox);
  EXPECT_EQ(ParseActionType("navigate"), ActionType::kNavigate);
  EXPECT_EQ(ParseActionType("back"), ActionType::kBack);
  EXPECT_EQ(ParseActionType("forward"), ActionType::kForward);
  EXPECT_EQ(ParseActionType("reload"), ActionType::kReload);
  EXPECT_EQ(ParseActionType("stop"), ActionType::kStop);
  EXPECT_EQ(ParseActionType("restore"), ActionType::kRestore);
  EXPECT_EQ(ParseActionType("move"), ActionType::kMove);
  EXPECT_EQ(ParseActionType("pin"), ActionType::kPin);
  EXPECT_EQ(ParseActionType("width"), ActionType::kWidth);
  EXPECT_EQ(ParseActionType("Activate"), std::nullopt);
  EXPECT_EQ(ParseActionType(""), std::nullopt);
}

TEST(SteadSidebarModelTest, ParseValues) {
  EXPECT_EQ(ParseIndex("3"), 3);
  EXPECT_EQ(ParseIndex(" 0 "), 0);
  EXPECT_EQ(ParseIndex("-1"), std::nullopt);
  EXPECT_EQ(ParseIndex("x"), std::nullopt);

  EXPECT_EQ(ParsePinned("1"), true);
  EXPECT_EQ(ParsePinned("0"), false);
  EXPECT_EQ(ParsePinned("true"), true);
  EXPECT_EQ(ParsePinned("yes"), std::nullopt);

  EXPECT_EQ(ParseWidth("236"), 236);
  EXPECT_EQ(ParseWidth("250.6"), 251);
  EXPECT_EQ(ParseWidth("10"), kMinSidebarWidth);
  EXPECT_EQ(ParseWidth("100000"), kMaxSidebarWidth);
  EXPECT_EQ(ParseWidth("0"), std::nullopt);
  EXPECT_EQ(ParseWidth("nan"), std::nullopt);
  EXPECT_EQ(ParseWidth(""), std::nullopt);
}

TEST(SteadSidebarModelTest, ParseNavigationUrl) {
  EXPECT_EQ(ParseNavigationUrl("https://example.com/a"),
            GURL("https://example.com/a"));
  EXPECT_EQ(ParseNavigationUrl("  example.com "), GURL("http://example.com/"));
  EXPECT_EQ(ParseNavigationUrl("javascript:alert(1)"), std::nullopt);
  EXPECT_EQ(ParseNavigationUrl("   "), std::nullopt);
}

}  // namespace
}  // namespace stead
