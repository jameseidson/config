#!/usr/bin/env python3
"""Fetch weather data from Open-Meteo and cache it for Ironbar."""

import argparse
import datetime
import fcntl
import json
import os
import sys
import tempfile
import time
import urllib.request
from pathlib import Path

CACHE_DIR = Path(os.environ.get("XDG_CACHE_HOME", Path.home() / ".cache")) / "ironbar"
CONFIG_DIR = Path(os.environ.get("XDG_CONFIG_HOME", Path.home() / ".config")) / "ironbar"
WEATHER_CACHE = CACHE_DIR / "weather.json"
WEATHER_LOCK = CACHE_DIR / "weather.lock"
LOCATION_CACHE = CACHE_DIR / "weather_location.json"
CONFIG_LOCATION = CONFIG_DIR / "weather_location.json"
ICON_DIR = Path("/usr/share/icons/Gruvbox-Plus-Dark/status/48")

CACHE_TTL_SECONDS = 600
LOCATION_TTL_SECONDS = 86400

# WMO Weather interpretation codes -> (label, day_icon, night_icon, severity)
WMO_CODES = {
    0:  ("Clear",           "weather-clear",                 "weather-clear-night",           0),
    1:  ("Mostly Clear",    "weather-few-clouds",            "weather-few-clouds-night",      0),
    2:  ("Partly Cloudy",   "weather-few-clouds",            "weather-few-clouds-night",      0),
    3:  ("Overcast",        "weather-overcast",              "weather-overcast",              0),
    45: ("Fog",             "weather-fog",                   "weather-fog",                   0),
    48: ("Rime Fog",        "weather-fog",                   "weather-fog",                   0),
    51: ("Light Drizzle",   "weather-showers-scattered-day", "weather-showers-scattered-night", 1),
    53: ("Drizzle",         "weather-showers-scattered-day", "weather-showers-scattered-night", 1),
    55: ("Heavy Drizzle",   "weather-showers-day",           "weather-showers-night",         1),
    56: ("Freezing Drizzle","weather-freezing-rain",         "weather-freezing-rain",         2),
    57: ("Freezing Drizzle","weather-freezing-rain",         "weather-freezing-rain",         2),
    61: ("Light Rain",      "weather-showers-scattered-day", "weather-showers-scattered-night", 1),
    63: ("Rain",            "weather-showers-day",           "weather-showers-night",         1),
    65: ("Heavy Rain",      "weather-showers-day",           "weather-showers-night",         2),
    66: ("Freezing Rain",   "weather-freezing-rain",         "weather-freezing-rain",         2),
    67: ("Freezing Rain",   "weather-freezing-rain",         "weather-freezing-rain",         2),
    71: ("Light Snow",      "weather-snow-scattered-day",    "weather-snow-scattered-night",  1),
    73: ("Snow",            "weather-snow",                  "weather-snow",                  2),
    75: ("Heavy Snow",      "weather-snow",                  "weather-snow",                  2),
    77: ("Snow Grains",     "weather-snow-scattered-day",    "weather-snow-scattered-night",  1),
    80: ("Light Showers",   "weather-showers-scattered-day", "weather-showers-scattered-night", 1),
    81: ("Showers",         "weather-showers-day",           "weather-showers-night",         1),
    82: ("Heavy Showers",   "weather-showers-day",           "weather-showers-night",         2),
    85: ("Snow Showers",    "weather-snow-scattered-day",    "weather-snow-scattered-night",  1),
    86: ("Heavy Snow",      "weather-snow",                  "weather-snow",                  2),
    95: ("Thunderstorm",    "weather-storm-day",             "weather-storm-night",           3),
    96: ("Thunderstorm",    "weather-storm-day",             "weather-storm-night",           3),
    99: ("Severe Storm",    "weather-storm-day",             "weather-storm-night",           3),
}

COMPASS_DIRS = (
    "N", "NNE", "NE", "ENE", "E", "ESE", "SE", "SSE",
    "S", "SSW", "SW", "WSW", "W", "WNW", "NW", "NNW",
)


def atomic_write_json(path: Path, data: dict) -> None:
    path.parent.mkdir(parents=True, exist_ok=True)
    fd, tmp_path = tempfile.mkstemp(dir=path.parent, prefix=f".{path.name}.", suffix=".tmp")
    try:
        with os.fdopen(fd, "w", encoding="utf-8") as f:
            json.dump(data, f)
        os.replace(tmp_path, path)
    except Exception:
        try:
            os.unlink(tmp_path)
        except OSError:
            pass
        raise


def read_json(path: Path) -> dict | None:
    try:
        return json.loads(path.read_text(encoding="utf-8"))
    except Exception:
        return None


def http_get_json(url: str, timeout: float = 8.0) -> dict:
    req = urllib.request.Request(url, headers={"User-Agent": "ironbar-weather/1.0"})
    with urllib.request.urlopen(req, timeout=timeout) as resp:
        return json.loads(resp.read().decode("utf-8"))


def get_location() -> dict:
    # 1. Environment variable override
    env_lat = os.environ.get("IRONBAR_WEATHER_LAT")
    env_lon = os.environ.get("IRONBAR_WEATHER_LON")
    if env_lat and env_lon:
        return {
            "lat": float(env_lat),
            "lon": float(env_lon),
            "city": os.environ.get("IRONBAR_WEATHER_CITY", "Custom"),
        }

    # 2. User config override
    cfg = read_json(CONFIG_LOCATION)
    if cfg and "lat" in cfg and "lon" in cfg:
        return cfg

    # 3. Cached IP location (if fresh)
    if LOCATION_CACHE.exists():
        age = time.time() - LOCATION_CACHE.stat().st_mtime
        cached = read_json(LOCATION_CACHE)
        if age < LOCATION_TTL_SECONDS and cached and "lat" in cached and "lon" in cached:
            return cached

    # 4. Auto-detect via IP geolocation (HTTPS first)
    providers = (
        ("https://ipwho.is/", "ipwhois"),
        ("http://ip-api.com/json/?fields=status,lat,lon,city,regionName", "ip-api"),
    )
    for url, kind in providers:
        try:
            res = http_get_json(url, timeout=5.0)
            if kind == "ipwhois" and res.get("success"):
                loc = {
                    "lat": float(res["latitude"]),
                    "lon": float(res["longitude"]),
                    "city": res.get("city", "Local"),
                }
            elif kind == "ip-api" and res.get("status") == "success":
                loc = {
                    "lat": float(res["lat"]),
                    "lon": float(res["lon"]),
                    "city": res.get("city", "Local"),
                }
            else:
                continue
            atomic_write_json(LOCATION_CACHE, loc)
            return loc
        except Exception:
            continue

    # 5. Stale cached location fallback
    stale = read_json(LOCATION_CACHE)
    if stale and "lat" in stale and "lon" in stale:
        return stale

    # 6. Final fallback (Los Angeles)
    return {"lat": 34.0522, "lon": -118.2437, "city": "Los Angeles"}


def wmo_info(code: int, is_day: bool = True) -> tuple[str, str, int]:
    label, day_icon, night_icon, sev = WMO_CODES.get(
        int(code), ("Unknown", "weather-none-available", "weather-none-available", 0)
    )
    icon = day_icon if is_day else night_icon
    if not (ICON_DIR / f"{icon}.svg").exists():
        icon = "weather-none-available"
    return label, icon, sev


def wind_compass(deg: float) -> str:
    return COMPASS_DIRS[int((deg + 11.25) / 22.5) % 16]


def fmt_time(iso_str: str, mode: str) -> str:
    dt = datetime.datetime.fromisoformat(iso_str)
    h = dt.hour % 12 or 12
    suffix = "am" if dt.hour < 12 else "pm"
    if mode == "short":
        return f"{h}{suffix}"
    if mode == "full":
        return f"{h}:00 {suffix}"
    return f"{h}:{dt.minute:02d}"


def describe_temp_band(temp_f: float) -> str:
    t = round(temp_f)
    decade = (t // 10) * 10
    rem = t % 10
    part = "low" if rem <= 3 else ("mid" if rem <= 6 else "upper")
    return f"the {part} {decade}s"


def comfort_tagline(feels_f: float, precip_prob: int, wind_mph: float) -> str:
    if feels_f < 32:
        return "Freezing Cold"
    if feels_f < 48:
        return "Brisk & Chilly"
    if feels_f < 60:
        return "Cool & Crisp"
    if feels_f <= 74:
        if wind_mph >= 18:
            return "Mild & Breezy"
        if precip_prob >= 60:
            return "Mild & Wet"
        return "Just Right"
    return "Warm" if feels_f <= 85 else "Hot"


def build_precip_summary(hourly: list[dict]) -> str:
    if not hourly:
        return "No precipitation expected over the next 8 hours."
    best = max(hourly, key=lambda h: (h["precip_prob"], h["precip"]))
    if best["precip_prob"] < 20 and best["precip"] < 0.01:
        return "No precipitation expected over the next 8 hours."

    code = best["weather_code"]
    if code >= 95:
        kind = "Thunderstorms"
    elif code in (71, 73, 75, 77, 85, 86):
        kind = "Snow"
    elif code in (51, 53, 55, 56, 57):
        kind = "Drizzle"
    elif code in (80, 81, 82):
        kind = "Showers"
    else:
        kind = "Rain"
    likelihood = "likely" if best["precip_prob"] >= 60 else "possible"
    return f"{kind} {likelihood} around {best['time_full']}."


def fetch_weather() -> dict:
    loc = get_location()
    url = (
        "https://api.open-meteo.com/v1/forecast"
        f"?latitude={loc['lat']:.4f}&longitude={loc['lon']:.4f}"
        "&current=temperature_2m,apparent_temperature,relative_humidity_2m,is_day,"
        "precipitation,weather_code,wind_speed_10m,wind_direction_10m"
        "&hourly=temperature_2m,precipitation_probability,precipitation,weather_code,is_day"
        "&daily=weather_code,temperature_2m_max,temperature_2m_min,sunrise,sunset,"
        "precipitation_sum,precipitation_probability_max,wind_speed_10m_max,wind_direction_10m_dominant"
        "&temperature_unit=fahrenheit&wind_speed_unit=mph&precipitation_unit=inch"
        "&timezone=auto&forecast_days=6"
    )
    raw = http_get_json(url, timeout=10.0)

    cur = raw["current"]
    hourly_raw = raw["hourly"]
    daily_raw = raw["daily"]

    cur_label, cur_icon, cur_sev = wmo_info(cur["weather_code"], bool(cur.get("is_day", 1)))

    # Next 8 hours starting from the current hour
    cur_hour_prefix = cur["time"][:13]
    start_idx = next(
        (i for i, t in enumerate(hourly_raw["time"]) if t[:13] >= cur_hour_prefix),
        0,
    )

    hourly = []
    for i in range(start_idx, min(start_idx + 8, len(hourly_raw["time"]))):
        code = int(hourly_raw["weather_code"][i])
        label, icon, sev = wmo_info(code, bool(hourly_raw["is_day"][i]))
        t_iso = hourly_raw["time"][i]
        hourly.append({
            "time": fmt_time(t_iso, "short"),
            "time_full": fmt_time(t_iso, "full"),
            "temp": round(hourly_raw["temperature_2m"][i]),
            "precip_prob": int(hourly_raw["precipitation_probability"][i] or 0),
            "precip": round(float(hourly_raw["precipitation"][i] or 0.0), 2),
            "weather_code": code,
            "condition": label,
            "icon": icon,
            "icon_path": str(ICON_DIR / f"{icon}.svg"),
            "severity": sev,
        })

    today_high = round(daily_raw["temperature_2m_max"][0])
    today_low = round(daily_raw["temperature_2m_min"][0])

    # Next 4 days (starting tomorrow, index 1..4)
    daily = []
    for i in range(1, min(5, len(daily_raw["time"]))):
        dt = datetime.date.fromisoformat(daily_raw["time"][i])
        label, icon, _ = wmo_info(int(daily_raw["weather_code"][i]), True)
        wind_spd = round(float(daily_raw["wind_speed_10m_max"][i] or 0.0))
        wind_dir = wind_compass(float(daily_raw["wind_direction_10m_dominant"][i] or 0.0))
        precip_sum = round(float(daily_raw["precipitation_sum"][i] or 0.0), 2)
        precip_prob = int(daily_raw["precipitation_probability_max"][i] or 0)
        if wind_spd >= 18 and "Rain" in label:
            label = "Rain/Wind"
        daily.append({
            "day": dt.strftime("%a").upper(),
            "high": round(daily_raw["temperature_2m_max"][i]),
            "low": round(daily_raw["temperature_2m_min"][i]),
            "condition": label,
            "icon": icon,
            "icon_path": str(ICON_DIR / f"{icon}.svg"),
            "precip_prob": precip_prob,
            "precip_sum": precip_sum,
            "wind_speed": wind_spd,
            "wind_dir": wind_dir,
            "bottom_text": f"{precip_sum:.2f}in" if precip_sum >= 0.01 else f"{wind_spd} mph {wind_dir}",
        })

    has_alert = cur_sev >= 3 or any(h["severity"] >= 3 for h in hourly[:4])
    feels_like = round(cur["apparent_temperature"])
    cur_wind = round(cur["wind_speed_10m"])
    city = loc.get("city", "Local")

    result = {
        "updated_at": int(time.time()),
        "city": city,
        "current": {
            "temp": round(cur["temperature_2m"]),
            "feels_like": feels_like,
            "humidity": int(cur["relative_humidity_2m"]),
            "wind_speed": cur_wind,
            "wind_deg": float(cur["wind_direction_10m"]),
            "wind_dir": wind_compass(float(cur["wind_direction_10m"])),
            "condition": cur_label,
            "icon": cur_icon,
            "icon_path": str(ICON_DIR / f"{cur_icon}.svg"),
            "tagline": f"{city} · {comfort_tagline(feels_like, hourly[0]['precip_prob'] if hourly else 0, cur_wind)}",
            "high": today_high,
            "low": today_low,
            "sunrise": fmt_time(daily_raw["sunrise"][0], "sun"),
            "sunset": fmt_time(daily_raw["sunset"][0], "sun"),
            "alert": has_alert,
        },
        "precip_summary": build_precip_summary(hourly),
        "temp_summary": f"Highs in {describe_temp_band(today_high)} and lows in {describe_temp_band(today_low)}.",
        "hourly": hourly,
        "daily": daily,
    }

    atomic_write_json(WEATHER_CACHE, result)
    return result


def load_weather(force: bool = False) -> dict | None:
    CACHE_DIR.mkdir(parents=True, exist_ok=True)
    with open(WEATHER_LOCK, "w", encoding="utf-8") as lock_f:
        fcntl.flock(lock_f, fcntl.LOCK_EX)
        if not force and WEATHER_CACHE.exists():
            age = time.time() - WEATHER_CACHE.stat().st_mtime
            if age < CACHE_TTL_SECONDS:
                cached = read_json(WEATHER_CACHE)
                if cached:
                    return cached
        try:
            return fetch_weather()
        except Exception:
            return read_json(WEATHER_CACHE)


def main() -> None:
    parser = argparse.ArgumentParser()
    parser.add_argument("--force", action="store_true", help="Force refresh")
    parser.add_argument("--bar-temp", action="store_true", help="Print bar temperature label")
    parser.add_argument("--bar-icon", action="store_true", help="Print bar GTK icon string")
    args = parser.parse_args()

    data = load_weather(force=args.force)
    if args.bar_temp:
        if not data:
            print("--°")
        else:
            cur = data["current"]
            prefix = "! " if cur.get("alert") else ""
            print(f"{prefix}{cur['temp']}°")
    elif args.bar_icon:
        icon = data["current"]["icon"] if data else "weather-none-available"
        print(f"icon:{icon}")
    else:
        if data:
            print(json.dumps(data, indent=2))
        else:
            sys.exit(1)


if __name__ == "__main__":
    main()
