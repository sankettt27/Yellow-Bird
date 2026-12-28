import L from 'leaflet';

/**
 * Fallback campus coordinates for Sapkal Knowledge Hub (Anjaneri, Nashik)
 * when school settings omit explicit coordinates.
 */
export const DEFAULT_COLLEGE_COORDS: [number, number] = [19.9355, 73.5750];
export const DEFAULT_COLLEGE_NAME = 'Sapkal Knowledge Hub';

export function resolveCollegeCoords(
  latitude?: number | null,
  longitude?: number | null,
): [number, number] {
  if (
    typeof latitude === 'number' &&
    typeof longitude === 'number' &&
    Number.isFinite(latitude) &&
    Number.isFinite(longitude) &&
    !(latitude === 0 && longitude === 0)
  ) {
    return [latitude, longitude];
  }
  return DEFAULT_COLLEGE_COORDS;
}

const baseUrl = import.meta.env.BASE_URL || '/';
const normalizedBase = baseUrl.endsWith('/') ? baseUrl : `${baseUrl}/`;
const COLLEGE_LOGO_URL = `${normalizedBase}college-logo.png`;

export const collegeLogoIcon = L.divIcon({
  html: `
    <div style="position:relative;width:44px;height:44px;">
      <div style="
        position:absolute;inset:2px;
        background:#ffffff;
        border-radius:50%;
        border:2.5px solid #16a34a;
        box-shadow:0 4px 12px rgba(22,163,74,0.35);
        overflow:hidden;
        display:flex;align-items:center;justify-content:center;
      ">
        <img src="${COLLEGE_LOGO_URL}" alt="College Logo" style="width:100%;height:100%;object-fit:contain;padding:2px;" />
      </div>
    </div>
  `,
  className: 'custom-college-logo-icon',
  iconSize: [44, 44],
  iconAnchor: [22, 22],
  popupAnchor: [0, -22],
});
