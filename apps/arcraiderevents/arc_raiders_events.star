"""
Applet: ARC Raid Events
Summary: ARC Raiders event timers
Description: Displays active and upcoming ARC Raiders in-game events with live countdown timers. Features official brand colors, logo-stripe accents, scrolling event names, and map locations. Filter by map, event type and server region with the configurable dropdowns. Data sourced from MetaForge.app.
Author: jeffver
"""

load("cache.star", "cache")
load("encoding/json.star", "json")
load("http.star", "http")
load("render.star", "render")
load("schema.star", "schema")
load("time.star", "time")

API_URL = "https://metaforge.app/api/arc-raiders/events-schedule"
CACHE_TTL = 300  # 5 minutes
MAX_ACTIVE = 6  # max concurrent events to cycle through (6 maps, ~4s each)

# Server region. Map conditions run on per-region schedules since patch 1.42.0.
# MetaForge defaults to "europe" when no region is sent.
# VERIFY this value: check the events-schedule request in browser DevTools on
# metaforge.app/arc-raiders/event-timers with North America selected.
DEFAULT_REGION = "north-america"
REGION_PARAM = "region"

# ARC Raiders brand colors (from logo stripes)
ARC_CYAN = "#00e5ff"  # Leftmost stripe
ARC_GREEN = "#00e050"  # Second stripe
ARC_YELLOW = "#ffd600"  # Third stripe
ARC_RED = "#ff3030"  # Rightmost stripe

# Dimmed variants for secondary text
ARC_CYAN_DIM = "#006670"
ARC_GREEN_DIM = "#005820"
ARC_YELLOW_DIM = "#665500"
ARC_RED_DIM = "#661414"

# Neutrals
WHITE = "#ffffff"
GRAY = "#9ca3af"
DARK_GRAY = "#374151"
BG_DARK = "#0a0a0f"

# Map short names to fit on 64px display
MAP_SHORT = {
    "Dam": "DAM",
    "Spaceport": "SPCE",
    "Buried City": "BCTY",
    "Blue Gate": "BGAT",
    "Stella Montis": "SMON",
    "Riven Tides": "RTID",
    "Pendola Pass": "PPAS",
}

# Event short names
EVENT_SHORT = {
    "Close Scrutiny": "CLOSE SCRUT",
    "Night Raid": "NIGHT RAID",
    "Electromagnetic Storm": "EM STORM",
    "Husk Graveyard": "HUSK GRAVE",
    "Bird City": "BIRD CITY",
    "Harvester": "HARVESTER",
    "Matriarch": "MATRIARCH",
    "Hurricane": "HURRICANE",
    "Hidden Bunker": "HID BUNKER",
    "Locked Gate": "LOCKED GATE",
    "Launch Tower Loot": "TOWER LOOT",
    "Prospecting Probes": "PROBES",
    "Uncovered Caches": "CACHES",
    "Lush Blooms": "LUSH BLOOM",
    "Beachcombing": "BEACHCOMB",
}

def get_short_map(map_name):
    return MAP_SHORT.get(map_name, map_name[:4].upper())

def get_short_event(event_name):
    return EVENT_SHORT.get(event_name, event_name[:12].upper())

NAME_MAX_CHARS = 16  # tom-thumb is 4px per glyph, 64px wide

def fit_event_name(name):
    """Use the full name if it fits, else the short alias, else hard-truncate."""
    if len(name) <= NAME_MAX_CHARS:
        return name
    short = EVENT_SHORT.get(name)
    if short:
        return short
    return name[:NAME_MAX_CHARS]

def pad_zero(n):
    """Pad a number with a leading zero if less than 10."""
    if n < 10:
        return "0" + str(int(n))
    return str(int(n))

def format_countdown(ms_remaining):
    """Format milliseconds remaining into a readable countdown."""
    if ms_remaining <= 0:
        return "NOW"
    total_seconds = int(ms_remaining / 1000)
    hours = int(total_seconds / 3600)
    minutes = int((total_seconds % 3600) / 60)
    seconds = total_seconds % 60
    if hours > 0:
        return str(hours) + ":" + pad_zero(minutes) + ":" + pad_zero(seconds)
    elif minutes > 0:
        return pad_zero(minutes) + ":" + pad_zero(seconds)
    else:
        return "0:" + pad_zero(seconds)

def truncate_name(name, max_chars):
    """Truncate name to fit display width."""
    if len(name) > max_chars:
        return name[:max_chars] + ".."
    return name

def error_screen(message):
    return render.Root(
        child = render.Box(
            render.Column(
                cross_align = "center",
                main_align = "center",
                children = [
                    render.Text("ARC RAIDERS", color = ARC_RED, font = "tom-thumb"),
                    render.Box(width = 64, height = 1, color = DARK_GRAY),
                    render.Text(message, color = ARC_YELLOW, font = "tom-thumb"),
                ],
            ),
        ),
    )

def fetch_events(region):
    """Fetch the event schedule for a region, with per-region caching."""
    cache_key = "arc_events_" + region
    cached = cache.get(cache_key)
    if cached != None:
        return json.decode(cached)

    rep = http.get(API_URL, params = {REGION_PARAM: region})
    if rep.status_code != 200:
        return None

    body = rep.json()
    events = body
    if type(body) == "dict":
        got = body.get("region")
        if got and got != region:
            print("arc_raiders_events: region mismatch, asked %s, got %s" % (region, got))
        events = body.get("data", [])

    cache.set(cache_key, json.encode(events), ttl_seconds = CACHE_TTL)
    return events

def merge_runs(events):
    """Merge back-to-back entries of the same event on the same map.

    MetaForge lists events in 1-hour slots, so an event that stays on one map
    for two hours shows up as two entries. Returns new dicts sorted by start.
    """
    ordered = sorted(events, key = lambda e: int(e["startTime"]))
    runs = []
    for e in ordered:
        start = int(e["startTime"])
        end = int(e["endTime"])
        if runs:
            last = runs[-1]
            if last["name"] == e["name"] and last["map"] == e["map"] and last["endTime"] == start:
                last["endTime"] = end
                continue
        runs.append({"name": e["name"], "map": e["map"], "startTime": start, "endTime": end})
    return runs

def split_row(label, label_color, countdown, timer_color, map_name, map_color):
    """Two lines: label + countdown, then the full map name."""
    return render.Column(
        children = [
            render.Row(
                expanded = True,
                main_align = "space_between",
                children = [
                    render.Text(label, color = label_color, font = "tom-thumb"),
                    render.Text(countdown, color = timer_color, font = "tom-thumb"),
                ],
            ),
            render.Text(map_name.upper(), color = map_color, font = "CG-pixel-3x5-mono"),
        ],
    )

def format_minutes(ms_remaining):
    """Whole minutes, rounded up: "1h 20m", "45m", "<1m"."""
    if ms_remaining <= 0:
        return "NOW"
    mins = (int(ms_remaining) + 59999) // 60000
    if mins >= 60:
        return str(mins // 60) + "h " + pad_zero(mins % 60) + "m"
    return str(mins) + "m"

def split_view(event_name, current, upcoming, now_ms):
    """Current and next occurrence of one event type on a single screen.

    current/upcoming are run dicts (or None). NOW shows time left; NEXT shows
    how long the event will run on the next map. Static frame, minute precision.
    """
    rows = []
    if current:
        rows.append(split_row("NOW", ARC_GREEN, format_minutes(current["endTime"] - now_ms), ARC_RED, current["map"], ARC_CYAN))
    else:
        rows.append(split_row("NOW", GRAY, "--", GRAY, "NOT ACTIVE", GRAY))
    rows.append(render.Box(width = 64, height = 1, color = "#806b00"))
    if upcoming:
        # How long the event will stay on the next map (static), e.g. "60m", "120m"
        duration_mins = (upcoming["endTime"] - upcoming["startTime"]) // 60000
        rows.append(split_row("NEXT", ARC_CYAN, str(duration_mins) + "m", ARC_CYAN, upcoming["map"], WHITE))
    else:
        rows.append(split_row("NEXT", GRAY, "--", GRAY, "NONE SCHEDULED", GRAY))

    return render.Root(
        child = render.Box(
            color = BG_DARK,
            child = render.Column(
                expanded = True,
                main_align = "space_between",
                children = [
                    render.Row(
                        expanded = True,
                        main_align = "center",
                        cross_align = "center",
                        children = [
                            render.Box(width = 1, height = 5, color = ARC_CYAN),
                            render.Box(width = 1, height = 5, color = ARC_GREEN),
                            render.Box(width = 1, height = 5, color = ARC_YELLOW),
                            render.Box(width = 1, height = 5, color = ARC_RED),
                            render.Box(width = 2, height = 1),
                            render.Text(fit_event_name(event_name).upper(), color = ARC_YELLOW, font = "tom-thumb"),
                        ],
                    ),
                ] + rows,
            ),
        ),
    )

def main(config):
    # Get current time in milliseconds
    now = time.now()
    now_ms = now.unix_nano // 1000000

    # Config
    map_filter = config.get("map_filter", "All")
    event_filter = config.get("event_filter", "All")
    region = config.get("region", DEFAULT_REGION)

    events = fetch_events(region)
    if events == None:
        return error_screen("API ERROR")

    # Filter by map if specified
    if map_filter != "All":
        events = [e for e in events if e["map"] == map_filter]

    # Filter by event type if specified
    if event_filter != "All":
        events = [e for e in events if e["name"] == event_filter]

        layout = config.get("layout", "split")
        if layout == "split":
            runs = merge_runs(events)
            current = None
            upcoming = None
            for r in runs:
                if r["startTime"] <= now_ms and now_ms < r["endTime"]:
                    current = r
                elif r["startTime"] > now_ms and upcoming == None:
                    upcoming = r
            return split_view(event_filter, current, upcoming, now_ms)

        # Rotating layout: merge back-to-back slots so "upcoming" is a real change
        events = merge_runs(events)

    # Separate into active and upcoming events
    active_events = []
    upcoming_events = []
    for event in events:
        start = int(event["startTime"])
        end = int(event["endTime"])
        if start <= now_ms and now_ms < end:
            active_events.append(event)
        elif start > now_ms and len(upcoming_events) < 6:
            upcoming_events.append(event)

    # Build event list for display
    display_events = []
    for event in active_events[:MAX_ACTIVE]:
        display_events.append({
            "name": event["name"],
            "map": event["map"],
            "remaining_ms": int(event["endTime"]) - now_ms,
            "type": "active",
        })

    # When filtering to one event type, also show when it next starts.
    # Ceasefire hops maps every hour, so this shows where it goes next.
    if event_filter != "All" and len(upcoming_events) > 0:
        nxt = sorted(upcoming_events, key = lambda e: int(e["startTime"]))[0]
        display_events.append({
            "name": nxt["name"],
            "map": nxt["map"],
            "remaining_ms": int(nxt["startTime"]) - now_ms,
            "type": "upcoming",
        })

    # Fallback if no events
    if len(display_events) == 0:
        return render.Root(
            child = render.Box(
                color = BG_DARK,
                child = render.Column(
                    cross_align = "center",
                    main_align = "center",
                    expanded = True,
                    children = [
                        render.Text("ARC RAIDERS", color = ARC_CYAN, font = "tom-thumb"),
                        render.Box(width = 64, height = 2),
                        render.Text("NO EVENTS", color = GRAY, font = "tom-thumb"),
                        render.Text("SCHEDULED", color = GRAY, font = "tom-thumb"),
                    ],
                ),
            ),
        )

    # Generate animated frames with live countdown
    # Each event shown for ~4 seconds, countdown ticks every second
    animation_frames = []
    seconds_per_event = 4
    frames_per_second = 10  # 10fps
    global_sec = 0

    for evt in display_events:
        for _ in range(seconds_per_event):
            remaining = evt["remaining_ms"] - (global_sec * 1000)
            if remaining < 0:
                remaining = 0
            countdown = format_countdown(remaining)
            global_sec = global_sec + 1

            if evt["type"] == "active":
                status_label = "ARC Raiders"
                status_color = WHITE
                timer_color = ARC_GREEN
                suffix = countdown
                suffix_color = ARC_RED
                name_color = ARC_YELLOW
            else:
                status_label = "UPCOMING"
                status_color = ARC_CYAN
                timer_color = ARC_CYAN
                suffix = countdown
                suffix_color = ARC_CYAN
                name_color = WHITE

            # Determine right-side content: logo stripes for active, countdown for upcoming
            if evt["type"] == "active":
                right_side = render.Row(
                    children = [
                        render.Box(width = 1, height = 5, color = ARC_CYAN),
                        render.Box(width = 1, height = 5, color = ARC_GREEN),
                        render.Box(width = 1, height = 5, color = ARC_YELLOW),
                        render.Box(width = 1, height = 5, color = ARC_RED),
                    ],
                )
            else:
                right_side = render.Text(countdown, color = timer_color, font = "tom-thumb")

            frame = render.Box(
                color = BG_DARK,
                child = render.Padding(
                    pad = (0, 0, 0, 0),
                    child = render.Column(
                        expanded = True,
                        main_align = "space_between",
                        children = [
                            render.Row(
                                expanded = True,
                                main_align = "center",
                                cross_align = "center",
                                children = [
                                    render.Row(
                                        children = [
                                            render.Box(width = 1, height = 5, color = ARC_CYAN),
                                            render.Box(width = 1, height = 5, color = ARC_GREEN),
                                            render.Box(width = 1, height = 5, color = ARC_YELLOW),
                                            render.Box(width = 1, height = 5, color = ARC_RED),
                                        ],
                                    ),
                                    render.Box(width = 1, height = 1),
                                    render.Text(status_label, color = status_color, font = "tom-thumb"),
                                    render.Box(width = 1, height = 1),
                                    right_side,
                                ],
                            ),
                            render.Column(
                                cross_align = "center",
                                children = [
                                    render.Box(width = 64, height = 1, color = "#007380"),
                                    render.Box(width = 64, height = 1, color = "#007028"),
                                    render.Text(fit_event_name(evt["name"]), color = name_color, font = "tom-thumb"),
                                    render.Box(width = 64, height = 1, color = "#806b00"),
                                    render.Box(width = 64, height = 1, color = "#801818"),
                                    # Map name centered just below the stripe bars
                                    render.Box(width = 64, height = 1),
                                    render.Text(evt["map"], color = ARC_CYAN, font = "CG-pixel-3x5-mono"),
                                ],
                            ),
                            # Countdown alone on the bottom row, right-aligned
                            render.Row(
                                expanded = True,
                                main_align = "end",
                                children = [
                                    render.Text(suffix, color = suffix_color, font = "tom-thumb"),
                                ],
                            ),
                        ],
                    ),
                ),
            )

            # Repeat this frame for 1 second of display time
            for _ in range(frames_per_second):
                animation_frames.append(frame)

    return render.Root(
        delay = 100,
        child = render.Animation(
            children = animation_frames,
        ),
    )

def get_schema():
    # Region values other than the default are unverified guesses in the same
    # slug style; adjust to match what the MetaForge API actually accepts.
    regions = [
        schema.Option(display = "North America", value = "north-america"),
        schema.Option(display = "Europe", value = "europe"),
        schema.Option(display = "South America", value = "south-america"),
        schema.Option(display = "Asia", value = "asia"),
        schema.Option(display = "Oceania", value = "oceania"),
    ]

    maps = [
        schema.Option(display = "All Maps", value = "All"),
        schema.Option(display = "Dam", value = "Dam"),
        schema.Option(display = "Spaceport", value = "Spaceport"),
        schema.Option(display = "Buried City", value = "Buried City"),
        schema.Option(display = "Blue Gate", value = "Blue Gate"),
        schema.Option(display = "Stella Montis", value = "Stella Montis"),
        schema.Option(display = "Riven Tides", value = "Riven Tides"),
        schema.Option(display = "Pendola Pass", value = "Pendola Pass"),
    ]

    event_types = [
        schema.Option(display = "All Events", value = "All"),
        schema.Option(display = "Ceasefire", value = "Ceasefire"),
        schema.Option(display = "ARC Frigate", value = "ARC Frigate"),
        schema.Option(display = "Bird City", value = "Bird City"),
        schema.Option(display = "Close Scrutiny", value = "Close Scrutiny"),
        schema.Option(display = "Cold Snap", value = "Cold Snap"),
        schema.Option(display = "Electromagnetic Storm", value = "Electromagnetic Storm"),
        schema.Option(display = "Harvester", value = "Harvester"),
        schema.Option(display = "Hidden Bunker", value = "Hidden Bunker"),
        schema.Option(display = "Hurricane", value = "Hurricane"),
        schema.Option(display = "Launch Tower Loot", value = "Launch Tower Loot"),
        schema.Option(display = "Locked Gate", value = "Locked Gate"),
        schema.Option(display = "Lush Blooms", value = "Lush Blooms"),
        schema.Option(display = "Matriarch", value = "Matriarch"),
        schema.Option(display = "Night Raid", value = "Night Raid"),
        schema.Option(display = "Prospecting Probes", value = "Prospecting Probes"),
        schema.Option(display = "Redirection", value = "Redirection"),
        schema.Option(display = "Snowblind", value = "Snowblind"),
    ]

    return schema.Schema(
        version = "1",
        fields = [
            schema.Dropdown(
                id = "region",
                name = "Server Region",
                desc = "Event schedule for your server region",
                icon = "globe",
                default = DEFAULT_REGION,
                options = regions,
            ),
            schema.Dropdown(
                id = "map_filter",
                name = "Map Filter",
                desc = "Filter events by map",
                icon = "map",
                default = "All",
                options = maps,
            ),
            schema.Dropdown(
                id = "event_filter",
                name = "Event Filter",
                desc = "Show only one event type (also shows when it next starts)",
                icon = "filter",
                default = "All",
                options = event_types,
            ),
            schema.Dropdown(
                id = "layout",
                name = "Layout",
                desc = "With an event filter: show now + next on one screen, or rotate between them",
                icon = "tableColumns",
                default = "split",
                options = [
                    schema.Option(display = "Now + Next (one screen)", value = "split"),
                    schema.Option(display = "Rotate", value = "rotate"),
                ],
            ),
        ],
    )
