# Many Mission Terminal

Surfaces every joinable mission on the Darktide mission board, not just the 16 the vanilla board has
slots for.

## What it does

- **Every map on one board.** The tile pool is grown and missions are laid out one tile per map, with
  a count badge when a map has more than one mission going.
- **Mission list.** Click a map to open a sortable table of its missions: time remaining, type,
  circumstance, side objective, and an icon per condition.
- **Filter panel.** Press **F** (Left Trigger / L2) to open the drawer, again to switch tabs, again to
  close it. Each tab is an accordion with one section open at a time - click a section header to open
  it, or click the open one to move to the next.
  - **Filters** decides what the board shows: mission type, condition, and side objective, with a
    match-any/match-all toggle. Campaign missions are hidden by default.
  - **Exclusions** decides what Quickplay refuses. Tick any map, condition, voice, or side objective
    and Quickplay will not put you in it.
- **Skip a voice you are tired of.** The Exclusions tab lists every mission giver and supporting
  speaker. Ticking one skips missions where they announce the briefing *or* chime in during the
  mission. The announcer is chosen per mission rather than per map, so the same map can be excluded on
  one instance and offered on another.
- **Skip grimoires and scriptures.** The Exclusions tab lists both side objectives. Ticking one stops
  Quickplay putting you in a mission that carries it.
- **Controller support in the drawer.** With the panel open, the D-pad moves between rows, **A** /
  **Cross** toggles a row or opens a section, and **B** closes the panel.
- **Quickplay screening.** When Exclusions are set, the mod inspects each mission you are matched into
  before the map loads. If it matches an exclusion it leaves the party and searches again, and it
  remembers what it rejected so the same mission is not retried. The Filters tab only changes what the
  board shows unless **Quickplay Follows Filters** is on. Screening is off by default while you are in a
  squad, because leaving the party to search again would break the squad up.
- **Region and latency in the matchmaking notification.** The "looking for a mission" notification
  names the region being searched and your latency to it.
- **Quickplay region rotation.** Off by default. A solo Quickplay search that finds nothing moves to the
  next region within a latency limit, nearest first, starting from the region chosen on the mission
  board. The game searches one region at a time, so regions are searched in turn rather than together.
- **Recently expired missions** stay joinable for a grace window and are listed under the live ones.
- **Bookmarks.** If [Many More Try](https://www.nexusmods.com/warhammer40kdarktide/mods/376) is
  installed, missions you have saved with it are marked in the list.

## Options

On the mission board's own options page:

- **Only Start New Missions** - Quickplay will leave and search again if it matches you into a mission
  that is already underway.
- **Only Play Event Missions** - Quickplay will leave and search again unless the mission is an Event
  mission. While this is on, Quickplay keeps searching indefinitely rather than stopping after eight
  requeues. It goes idle when no Event missions are running at your difficulty, so it cannot leave you
  searching for something that does not exist.
- **Quickplay Follows Filters** - Quickplay will leave and search again unless the mission is one the
  Filters tab would show on the board, so mission type, condition and side objective all apply to
  matchmaking and not just the board. While this is on, Quickplay keeps searching indefinitely rather
  than stopping after eight requeues.
- **Ignore All Of The Above In A Squad** - on by default. While you have squad members, Quickplay takes
  whatever it is given and none of the three options above apply. Screening works by leaving the party
  and searching again, which drops you out of your squad rather than just out of the queue, so there is
  no way to screen a squad's matchmaking without breaking the squad up. Turn this off only if you are
  willing to be ejected from your squad mid-search. It does not affect the board or the Filters tab.

In the mod options menu:

- **Recently Expired** - include recently expired missions, which are still joinable for a while.
- **Announce skipped Quickplay missions** - show a notification each time a mission is skipped, and
  why.
- **Show region and latency in the matchmaking notification** - on by default. Applies to picked
  missions as well as Quickplay. The region shown is the one being searched.
- **Rotate Quickplay regions while searching solo** - off by default. Each region is searched for
  **Seconds per region**, then the search is cancelled and restarted on the next region. A skipped
  mission also moves the search on. Inactive while you have squad members, because each restart would
  prompt the whole squad again. The cancel notification is hidden for these restarts.
- **Maximum region latency (ms)** - default 190. Regions above this latency are left out of the
  rotation. The region chosen on the mission board is always included.
- **Seconds per region** - default 8.
- **Hold the starting region after a full cycle** - on by default. When every region has been searched
  once with no match, the search returns to the starting region and stays there without restarting, so
  the matchmaker has time to start a new mission. Pressing Quickplay again starts a new cycle.
- **Debug logging** - off by default. Writes matchmaking screening and fetch error details to the
  console log.

## Requires

Nothing. [Many More Try](https://www.nexusmods.com/warhammer40kdarktide/mods/376) is optional - it
adds the bookmark column and lets you re-queue a saved mission from chat.

## Incompatible with

Other mods that rearrange the mission board (MissionGrid, StoryReplay, sorted_mission_grid). The mod
warns in-game if it detects one.

Plays nicely with [Quickest Play](https://www.nexusmods.com/warhammer40kdarktide/mods/105) - when a
mission is skipped, its auto-queue is cancelled first so the two do not fight over the party. With
region rotation on, each Quickest Play restart also moves to the next region, and its restart is paused
while the starting region is being held.
