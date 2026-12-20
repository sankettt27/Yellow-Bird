"""
Reverse geocoding utility using Nominatim (OpenStreetMap).
Free, no API key required. Returns human-friendly location data from coordinates.
"""

import logging
import asyncio
from urllib.parse import quote

from app.core.config import get_settings

logger = logging.getLogger(__name__)

# Use httpx for async HTTP requests (we'll fall back to urllib if not available)
try:
    import httpx
    HAS_HTTPX = True
except ImportError:
    HAS_HTTPX = False

NOMINATIM_URL = "https://nominatim.openstreetmap.org/reverse"
USER_AGENT = "YellowBird-SchoolBusTracker/1.0"


async def reverse_geocode(lat: float, lng: float) -> dict:
    """
    Reverse geocode coordinates into a human-friendly location.
    Prefers Google Places (New) nearby landmark lookup when GOOGLE_MAPS_API_KEY is
    configured, falling back to Nominatim cleanly.
    """
    google_landmark = await _nearest_google_landmark(lat, lng)
    try:
        if HAS_HTTPX:
            base = await _geocode_httpx(lat, lng)
        else:
            base = await _geocode_urllib(lat, lng)
    except Exception as e:
        logger.warning(f"Reverse geocoding failed for ({lat}, {lng}): {e}")
        base = _fallback_result(lat, lng)

    if google_landmark and not base.get("landmark"):
        base["landmark"] = google_landmark
        if not str(base.get("name") or "").lower().startswith("near "):
            base["name"] = f"Near {google_landmark}"
    return base


async def _geocode_httpx(lat: float, lng: float) -> dict:
    """Use httpx for async reverse geocoding."""
    params = {
        "lat": lat,
        "lon": lng,
        "format": "json",
        "addressdetails": 1,
        "zoom": 18,
        "accept-language": "en",
    }
    headers = {"User-Agent": USER_AGENT}
    
    async with httpx.AsyncClient(timeout=5.0) as client:
        response = await client.get(NOMINATIM_URL, params=params, headers=headers)
        response.raise_for_status()
        data = response.json()
    
    return _parse_nominatim_response(data, lat, lng)


async def _geocode_urllib(lat: float, lng: float) -> dict:
    """Fallback using urllib (runs in thread pool to avoid blocking)."""
    import urllib.request
    import json
    
    url = (
        f"{NOMINATIM_URL}?lat={lat}&lon={lng}"
        f"&format=json&addressdetails=1&zoom=18&accept-language=en"
    )
    req = urllib.request.Request(url, headers={"User-Agent": USER_AGENT})
    
    def _fetch():
        with urllib.request.urlopen(req, timeout=5) as resp:
            return json.loads(resp.read().decode())
    
    loop = asyncio.get_event_loop()
    data = await loop.run_in_executor(None, _fetch)
    return _parse_nominatim_response(data, lat, lng)


def _parse_nominatim_response(data: dict, lat: float, lng: float) -> dict:
    """Parse Nominatim JSON response into our standardized format."""
    if not data or "error" in data:
        return _fallback_result(lat, lng)
    
    address = data.get("address", {})
    
    # Extract landmark — Nominatim often returns amenity/building/tourism
    landmark = (
        address.get("amenity")
        or address.get("tourism")
        or address.get("building")
        or address.get("shop")
        or address.get("leisure")
        or address.get("place_of_worship")
        or address.get("historic")
    )
    
    # Extract street/road
    street = address.get("road") or address.get("pedestrian") or address.get("footway")
    
    # Extract locality (suburb/neighbourhood/village)
    locality = (
        address.get("suburb")
        or address.get("neighbourhood")
        or address.get("village")
        or address.get("hamlet")
        or address.get("residential")
    )
    
    # Extract city
    city = (
        address.get("city")
        or address.get("town")
        or address.get("municipality")
        or address.get("county")
    )
    
    state = address.get("state")
    postal_code = address.get("postcode")
    display_name = data.get("display_name", "")
    
    # Build a human-friendly stop name
    name = _build_stop_name(landmark, street, locality, lat, lng)
    
    return {
        "landmark": f"Near {landmark}" if landmark else None,
        "street": street,
        "locality": locality,
        "city": city,
        "state": state,
        "postal_code": postal_code,
        "display_name": display_name,
        "name": name,
    }


def _build_stop_name(
    landmark: str | None,
    street: str | None,
    locality: str | None,
    lat: float,
    lng: float,
) -> str:
    """Build a user-friendly stop name from geocoding results."""
    parts = []
    
    if landmark:
        parts.append(f"Near {landmark}")
    if street:
        parts.append(street)
    elif locality:
        parts.append(locality)
    
    if parts:
        return ", ".join(parts)
    
    # Absolute fallback
    return f"Pickup Point ({lat:.4f}, {lng:.4f})"


def _fallback_result(lat: float, lng: float) -> dict:
    """Return minimal result when geocoding fails."""
    return {
        "landmark": None,
        "street": None,
        "locality": None,
        "city": None,
        "state": None,
        "postal_code": None,
        "display_name": f"Location ({lat:.6f}, {lng:.6f})",
        "name": f"Pickup Point ({lat:.4f}, {lng:.4f})",
    }


NOMINATIM_SEARCH_URL = "https://nominatim.openstreetmap.org/search"
PLACES_TEXT_SEARCH_URL = "https://places.googleapis.com/v1/places:searchText"
PLACES_NEARBY_SEARCH_URL = "https://places.googleapis.com/v1/places:searchNearby"


async def _nearest_google_landmark(lat: float, lng: float) -> str | None:
    api_key = (get_settings().GOOGLE_MAPS_API_KEY or "").strip()
    if not api_key or not HAS_HTTPX:
        return None
    try:
        async with httpx.AsyncClient(timeout=4.0) as client:
            resp = await client.post(
                PLACES_NEARBY_SEARCH_URL,
                headers={
                    "Content-Type": "application/json",
                    "X-Goog-Api-Key": api_key,
                    "X-Goog-FieldMask": "places.displayName,places.location",
                },
                json={
                    "locationRestriction": {
                        "circle": {
                            "center": {"latitude": lat, "longitude": lng},
                            "radius": 180.0,
                        }
                    },
                    "maxResultCount": 3,
                    "regionCode": "IN",
                },
            )
            if resp.status_code == 200:
                places = resp.json().get("places") or []
                for p in places:
                    name = ((p.get("displayName") or {}).get("text") or "").strip()
                    if name:
                        return name
    except Exception as exc:
        logger.debug("Google Places nearby lookup skipped for (%s, %s): %s", lat, lng, exc)
    return None


async def _search_google_places_nashik(query: str) -> list[dict]:
    api_key = (get_settings().GOOGLE_MAPS_API_KEY or "").strip()
    if not api_key or not HAS_HTTPX:
        return []
    try:
        async with httpx.AsyncClient(timeout=6.0) as client:
            resp = await client.post(
                PLACES_TEXT_SEARCH_URL,
                headers={
                    "Content-Type": "application/json",
                    "X-Goog-Api-Key": api_key,
                    "X-Goog-FieldMask": "places.id,places.displayName,places.formattedAddress,places.location",
                },
                json={
                    "textQuery": query,
                    "locationBias": {
                        "circle": {
                            "center": {"latitude": 19.9975, "longitude": 73.7898},
                            "radius": 65000.0,
                        }
                    },
                    "maxResultCount": 8,
                    "regionCode": "IN",
                },
            )
            if resp.status_code != 200:
                return []
            out: list[dict] = []
            for p in resp.json().get("places") or []:
                loc = p.get("location") or {}
                lat = loc.get("latitude")
                lng = loc.get("longitude")
                name = ((p.get("displayName") or {}).get("text") or "").strip()
                if not name or lat is None or lng is None:
                    continue
                addr = str(p.get("formattedAddress") or "").strip()
                is_nashik = (19.45 <= float(lat) <= 20.85 and 73.25 <= float(lng) <= 74.95) or ("nashik" in addr.lower())
                out.append({
                    "name": name,
                    "subtitle": addr[:120] or "Nashik, Maharashtra",
                    "latitude": float(lat),
                    "longitude": float(lng),
                    "is_nashik_priority": is_nashik,
                })
            return out
    except Exception as exc:
        logger.warning("Google Places text search failed for %r: %s", query, exc)
        return []


async def nearby_nashik_landmarks(lat: float, lng: float) -> list[dict]:
    """Fetch nearby Google Places (New) landmarks around (lat, lng) when configured."""
    api_key = (get_settings().GOOGLE_MAPS_API_KEY or "").strip()
    if not api_key or not HAS_HTTPX:
        return []
    try:
        async with httpx.AsyncClient(timeout=5.0) as client:
            resp = await client.post(
                PLACES_NEARBY_SEARCH_URL,
                headers={
                    "Content-Type": "application/json",
                    "X-Goog-Api-Key": api_key,
                    "X-Goog-FieldMask": "places.id,places.displayName,places.formattedAddress,places.location",
                },
                json={
                    "locationRestriction": {
                        "circle": {
                            "center": {"latitude": lat, "longitude": lng},
                            "radius": 900.0,
                        }
                    },
                    "maxResultCount": 10,
                    "regionCode": "IN",
                },
            )
            if resp.status_code != 200:
                return []
            out: list[dict] = []
            for p in resp.json().get("places") or []:
                loc = p.get("location") or {}
                plat = loc.get("latitude")
                plng = loc.get("longitude")
                name = ((p.get("displayName") or {}).get("text") or "").strip()
                if not name or plat is None or plng is None:
                    continue
                addr = str(p.get("formattedAddress") or "").strip()
                out.append({
                    "name": name,
                    "subtitle": addr[:120] or "Nashik, Maharashtra",
                    "latitude": float(plat),
                    "longitude": float(plng),
                    "is_nashik_priority": True,
                })
            return out
    except Exception as exc:
        logger.debug("Google Places nearby list failed for (%s, %s): %s", lat, lng, exc)
        return []


async def search_nashik_landmarks(query: str) -> list[dict]:
    """Forward-geocode landmarks with Nashik City & District bounding priority."""
    clean = (query or "").strip()
    if not clean:
        return []

    google_results = await _search_google_places_nashik(clean)
    if google_results:
        google_results.sort(key=lambda r: (0 if r["is_nashik_priority"] else 1))
        return google_results

    params = {
        "q": f"{clean}, Nashik, Maharashtra, India",
        "format": "jsonv2",
        "addressdetails": 1,
        "limit": 8,
        "countrycodes": "in",
        "viewbox": "73.25,20.75,74.85,19.45",
        "bounded": 0,
        "accept-language": "en",
    }
    headers = {"User-Agent": USER_AGENT}
    raw_items: list = []

    try:
        if HAS_HTTPX:
            async with httpx.AsyncClient(timeout=6.0) as client:
                resp = await client.get(NOMINATIM_SEARCH_URL, params=params, headers=headers)
                resp.raise_for_status()
                raw_items = resp.json()
        else:
            import json
            import urllib.request

            qs = "&".join(f"{k}={quote(str(v))}" for k, v in params.items())
            req = urllib.request.Request(f"{NOMINATIM_SEARCH_URL}?{qs}", headers=headers)

            def _fetch():
                with urllib.request.urlopen(req, timeout=6) as resp:
                    return json.loads(resp.read().decode())

            loop = asyncio.get_event_loop()
            raw_items = await loop.run_in_executor(None, _fetch)
    except Exception as exc:
        logger.warning("Nashik landmark search failed for %r: %s", clean, exc)
        return []

    results: list[dict] = []
    if isinstance(raw_items, list):
        for item in raw_items:
            if not isinstance(item, dict):
                continue
            try:
                lat = float(item.get("lat"))
                lng = float(item.get("lon"))
            except (TypeError, ValueError):
                continue
            display = str(item.get("display_name") or "")
            raw_name = str(item.get("name") or "").strip()
            name = raw_name or (display.split(",")[0].strip() if display else "")
            if not name:
                continue
            is_nashik = (19.45 <= lat <= 20.85 and 73.25 <= lng <= 74.95) or ("nashik" in display.lower())
            subtitle = ", ".join(p.strip() for p in display.split(",") if p.strip() and p.strip() != name)[:120]
            results.append({
                "name": name,
                "subtitle": subtitle or ("Nashik District, Maharashtra" if is_nashik else "Maharashtra, India"),
                "latitude": lat,
                "longitude": lng,
                "is_nashik_priority": is_nashik,
            })

    results.sort(key=lambda r: (0 if r["is_nashik_priority"] else 1))
    return results
