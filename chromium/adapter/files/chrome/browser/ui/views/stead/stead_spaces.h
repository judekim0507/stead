// Copyright 2026 The Stead Authors
// This Source Code Form is subject to the terms of the Mozilla Public
// License, v. 2.0. If a copy of the MPL was not distributed with this
// file, You can obtain one at https://mozilla.org/MPL/2.0/.

// The spaces, app-wide and in order, kept in Local State ("stead.spaces",
// registered by patch 0017). Each belongs to one profile, whose data its
// tabs use; spaces of the same profile share that data.

#ifndef CHROME_BROWSER_UI_VIEWS_STEAD_STEAD_SPACES_H_
#define CHROME_BROWSER_UI_VIEWS_STEAD_STEAD_SPACES_H_

#include <stddef.h>

#include <map>
#include <string>
#include <string_view>
#include <vector>

class Profile;
class BrowserWindowInterface;

namespace content {
class WebContents;
}

namespace stead {

inline constexpr char kSpacesPref[] = "stead.spaces";

// The colors a space can be, by name; Settings and the sidebar draw them.
inline constexpr const char* kSpaceColors[] = {
    "gray", "green", "blue", "purple", "yellow", "pink", "red", "orange"};
// Whether `color` is one of them (or empty, the first).
bool IsSpaceColor(std::string_view color);
// Its 0xRRGGBB, as the sidebar and Settings draw it; the first's for any
// other name.
int SpaceColorRgb(std::string_view color);

struct SpaceInfo {
  std::string id;
  std::string name;
  std::string color;    // One of kSpaceColors; empty is the first.
  std::string profile;  // The profile directory's base name ("Default").

  bool operator==(const SpaceInfo&) const = default;
};

// The key a space names its profile by.
std::string ProfileKey(Profile* profile);

// Every space, in order.
std::vector<SpaceInfo> AllSpaces();

// `profile`'s spaces, in order. A profile without one is given its first:
// "Personal" for the very first, else named after the profile.
std::vector<SpaceInfo> SpacesFor(Profile* profile);

// Gives the profile `key` a first space named `name`, unless it has one.
void EnsureSpaceFor(const std::string& key, const std::string& name);

// Ids are short and plain: [0-9a-z-], at most 64 characters.
bool IsValidSpaceId(std::string_view id);
std::string NewSpaceId();
// "Space 2", "Space 3"…: the first name no space has.
std::string NextSpaceName();

// Gives a profile just made for a space that space: the first one it was
// already given (Settings and new windows give every profile one) is renamed
// and recolored, else `space` is added. Returns its id, or empty on failure.
std::string ClaimFirstSpace(SpaceInfo space);

// Appends `space`, unless its id is taken or invalid. Returns whether added.
bool AddSpace(SpaceInfo space);
// Replaces the space with `space.id`'s name, color and profile.
bool UpdateSpace(const SpaceInfo& space);
// Removes it, unless it is its profile's last.
bool RemoveSpace(std::string_view id);
// Moves it to `index` in the whole list.
bool MoveSpace(std::string_view id, size_t index);

// The window owns the session file. Its tabs can each use a different
// regular profile for navigation, storage and per-tab services.
inline constexpr char kProfileExtraDataKey[] = "stead.profile";
Profile* NavigationProfile(BrowserWindowInterface* browser,
                           content::WebContents* source);
void BindTabToWindow(content::WebContents* contents, Profile* window_profile);
Profile* SessionProfile(content::WebContents* contents);
Profile* RestoreProfile(Profile* fallback,
                        const std::map<std::string, std::string>& extra_data);

// Saves `contents`' space in its window's session, so it comes back there.
void SaveSpaceInSession(content::WebContents* contents);

}  // namespace stead

#endif  // CHROME_BROWSER_UI_VIEWS_STEAD_STEAD_SPACES_H_
