import api from '@/lib/api';

export interface NashikLandmarkSuggestion {
  name: string;
  subtitle: string;
  latitude: number;
  longitude: number;
  is_nashik_priority: boolean;
}

export const NASHIK_DEFAULT_CENTER = {
  latitude: 19.9975,
  longitude: 73.7898,
};

/** Curated Nashik City, Campus Corridor, and Nashik District priority landmarks. */
export const CURATED_NASHIK_LANDMARKS: NashikLandmarkSuggestion[] = [
  { name: 'Sapkal Knowledge Hub (Anjaneri Campus)', subtitle: 'Trimbakeshwar Rd • Nashik District', latitude: 19.9355, longitude: 73.5750, is_nashik_priority: true },
  { name: 'Bardan Phata', subtitle: 'Gangapur-Satpur Link • Nashik City', latitude: 20.0085, longitude: 73.7530, is_nashik_priority: true },
  { name: 'CBS (Central Bus Stand)', subtitle: 'Shalimar • Nashik City', latitude: 19.9975, longitude: 73.7898, is_nashik_priority: true },
  { name: 'Ashok Stambh', subtitle: 'Raviwar Karanja • Nashik City', latitude: 20.0063, longitude: 73.7878, is_nashik_priority: true },
  { name: 'Ashok Nagar (Satpur)', subtitle: 'Satpur MIDC • Nashik City', latitude: 20.0020, longitude: 73.7435, is_nashik_priority: true },
  { name: 'Ashok Police Chowk', subtitle: 'Satpur • Nashik City', latitude: 19.9985, longitude: 73.7405, is_nashik_priority: true },
  { name: 'Shivaji Nagar', subtitle: 'Satpur • Nashik City', latitude: 20.0040, longitude: 73.7480, is_nashik_priority: true },
  { name: 'Shramik Nagar', subtitle: 'Satpur • Nashik City', latitude: 20.0005, longitude: 73.7455, is_nashik_priority: true },
  { name: 'Dhruv Nagar', subtitle: 'Gangapur Road • Nashik City', latitude: 20.0110, longitude: 73.7495, is_nashik_priority: true },
  { name: 'Sadhna Misal (Chunchale)', subtitle: 'Gangapur-Anjaneri Corridor • Nashik', latitude: 20.0058, longitude: 73.7190, is_nashik_priority: true },
  { name: 'College Road (BYK / HPT)', subtitle: 'Canada Corner • Nashik City', latitude: 20.0062, longitude: 73.7664, is_nashik_priority: true },
  { name: 'Gangapur Road (Jehan Circle)', subtitle: 'Gangapur Road • Nashik City', latitude: 20.0145, longitude: 73.7580, is_nashik_priority: true },
  { name: 'Panchavati (Nimani Bus Stand)', subtitle: 'Panchavati • Nashik City', latitude: 20.0110, longitude: 73.7960, is_nashik_priority: true },
  { name: 'Makhmalabad', subtitle: 'Panchavati North • Nashik City', latitude: 20.0308, longitude: 73.7815, is_nashik_priority: true },
  { name: 'Dwarka Circle', subtitle: 'Mumbai-Agra Hwy • Nashik City', latitude: 19.9905, longitude: 73.7995, is_nashik_priority: true },
  { name: 'Mumbai Naka', subtitle: 'Central Nashik • Nashik City', latitude: 19.9892, longitude: 73.7852, is_nashik_priority: true },
  { name: 'CIDCO (Trimurti Chowk)', subtitle: 'CIDCO • Nashik City', latitude: 19.9675, longitude: 73.7535, is_nashik_priority: true },
  { name: 'Pathardi Phata (Ambad)', subtitle: 'Ambad MIDC / Mumbai Hwy • Nashik City', latitude: 19.9455, longitude: 73.7615, is_nashik_priority: true },
  { name: 'Satpur MIDC (ABB Circle)', subtitle: 'Satpur • Nashik City', latitude: 19.9942, longitude: 73.7330, is_nashik_priority: true },
  { name: 'Indira Nagar', subtitle: 'South Nashik • Nashik City', latitude: 19.9698, longitude: 73.7795, is_nashik_priority: true },
  { name: 'Nashik Road Railway Station', subtitle: 'Nashik Road • Nashik City', latitude: 19.9482, longitude: 73.8421, is_nashik_priority: true },
  { name: 'Bytco Point (Nashik Road)', subtitle: 'Nashik-Pune Hwy • Nashik City', latitude: 19.9554, longitude: 73.8355, is_nashik_priority: true },
  { name: 'Jail Road', subtitle: 'Nashik Road • Nashik City', latitude: 19.9625, longitude: 73.8370, is_nashik_priority: true },
  { name: 'Trimbakeshwar Bus Stand', subtitle: 'Trimbakeshwar • Nashik District', latitude: 19.9322, longitude: 73.5307, is_nashik_priority: true },
  { name: 'Ozar Airport (HAL Township)', subtitle: 'Ozar • Nashik District', latitude: 20.1194, longitude: 73.9136, is_nashik_priority: true },
  { name: 'Sinnar Bus Stand', subtitle: 'Sinnar • Nashik District', latitude: 19.8456, longitude: 73.9986, is_nashik_priority: true },
  { name: 'Niphad', subtitle: 'Niphad Taluka • Nashik District', latitude: 20.0725, longitude: 74.1068, is_nashik_priority: true },
  { name: 'Dindori', subtitle: 'Dindori Taluka • Nashik District', latitude: 20.2035, longitude: 73.8380, is_nashik_priority: true },
  { name: 'Pimpalgaon Baswant', subtitle: 'NH-3 Corridor • Nashik District', latitude: 20.1680, longitude: 73.9920, is_nashik_priority: true },
  { name: 'Igatpuri Railway Station', subtitle: 'Igatpuri • Nashik District', latitude: 19.6967, longitude: 73.5625, is_nashik_priority: true },
  { name: 'Lasalgaon', subtitle: 'Lasalgaon • Nashik District', latitude: 20.1419, longitude: 74.2297, is_nashik_priority: true },
  { name: 'Yeola', subtitle: 'Yeola Taluka • Nashik District', latitude: 20.0422, longitude: 74.4892, is_nashik_priority: true },
  { name: 'Manmad Junction', subtitle: 'Manmad • Nashik District', latitude: 20.2551, longitude: 74.4384, is_nashik_priority: true },
  { name: 'Malegaon Camp', subtitle: 'Malegaon • Nashik District', latitude: 20.5579, longitude: 74.5089, is_nashik_priority: true },
];

export async function searchNashikLandmarks(rawQuery: string): Promise<NashikLandmarkSuggestion[]> {
  const q = rawQuery.trim();
  if (!q) {
    return CURATED_NASHIK_LANDMARKS.slice(0, 8);
  }

  const lower = q.toLowerCase();
  const prefixMatches: NashikLandmarkSuggestion[] = [];
  const otherLocalMatches: NashikLandmarkSuggestion[] = [];

  for (const item of CURATED_NASHIK_LANDMARKS) {
    const hay = `${item.name} ${item.subtitle}`.toLowerCase();
    if (item.name.toLowerCase().startsWith(lower)) {
      prefixMatches.push(item);
    } else if (hay.includes(lower)) {
      otherLocalMatches.push(item);
    }
  }

  const combined = [...prefixMatches, ...otherLocalMatches];

  try {
    const res = await api.get<NashikLandmarkSuggestion[]>('/routes/landmarks/search', {
      params: { q },
    });
    const remote = Array.isArray(res.data) ? res.data : [];
    for (const item of remote) {
      const duplicate = combined.some(
        (existing) =>
          existing.name.toLowerCase() === item.name.toLowerCase() ||
          (Math.abs(existing.latitude - item.latitude) < 0.0012 &&
            Math.abs(existing.longitude - item.longitude) < 0.0012)
      );
      if (!duplicate) {
        combined.push(item);
      }
    }
  } catch {
    // Keep curated Nashik priority landmarks available offline/if backend search unavailable.
  }

  combined.sort((a, b) => Number(b.is_nashik_priority) - Number(a.is_nashik_priority));
  return combined.slice(0, 12);
}

export async function reverseLookupLandmark(lat: number, lng: number): Promise<string | null> {
  try {
    const res = await api.get<{ landmark?: string; name?: string; locality?: string }>(
      '/routes/landmarks/reverse',
      { params: { lat, lng } }
    );
    const data = res.data;
    if (data?.landmark) {
      return data.landmark.toLowerCase().startsWith('near ')
        ? data.landmark
        : `Near ${data.landmark}`;
    }
    if (data?.name) return data.name;
    if (data?.locality) return data.locality;
  } catch {
    // Ignore reverse lookup failure and keep manual name editable.
  }
  return null;
}
