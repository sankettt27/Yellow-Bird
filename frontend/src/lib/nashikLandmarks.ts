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

/** Expanded curated catalog of 75+ Nashik City, Campus Corridors, Chowks, and Nashik District towns & stops. */
export const CURATED_NASHIK_LANDMARKS: NashikLandmarkSuggestion[] = [
  // Campus & Trimbakeshwar Rd Corridor
  { name: 'Sapkal Knowledge Hub (Anjaneri Campus)', subtitle: 'Trimbakeshwar Rd • Nashik District', latitude: 19.9355, longitude: 73.5750, is_nashik_priority: true },
  { name: 'Anjaneri Phata', subtitle: 'Trimbakeshwar Rd • Nashik District', latitude: 19.9328, longitude: 73.5680, is_nashik_priority: true },
  { name: 'Mahiravani', subtitle: 'Trimbakeshwar Rd • Nashik', latitude: 19.9610, longitude: 73.6335, is_nashik_priority: true },
  { name: 'Talegaon Anjaneri', subtitle: 'Trimbakeshwar Rd • Nashik District', latitude: 19.9410, longitude: 73.5955, is_nashik_priority: true },
  { name: 'Pegalwadi', subtitle: 'Trimbakeshwar Rd • Nashik District', latitude: 19.9378, longitude: 73.5490, is_nashik_priority: true },
  { name: 'Trimbakeshwar Bus Stand', subtitle: 'Trimbakeshwar • Nashik District', latitude: 19.9322, longitude: 73.5307, is_nashik_priority: true },
  { name: 'Gangapur Dam', subtitle: 'Gangapur • Nashik', latitude: 20.0255, longitude: 73.6815, is_nashik_priority: true },
  { name: 'Sadhna Misal (Chunchale)', subtitle: 'Gangapur-Anjaneri Corridor • Nashik', latitude: 20.0058, longitude: 73.7190, is_nashik_priority: true },
  { name: 'Chunchale Phata', subtitle: 'Ambad-Satpur Link • Nashik City', latitude: 19.9922, longitude: 73.7185, is_nashik_priority: true },

  // Gangapur Rd, College Rd & Satpur
  { name: 'Bardan Phata', subtitle: 'Gangapur-Satpur Link • Nashik City', latitude: 20.0085, longitude: 73.7530, is_nashik_priority: true },
  { name: 'Amrut Garden', subtitle: 'Gangapur Road • Nashik City', latitude: 20.0118, longitude: 73.7555, is_nashik_priority: true },
  { name: 'R.K. Stop / Papaya Nursery', subtitle: 'Trimbak Naka / Gangapur • Nashik City', latitude: 19.9958, longitude: 73.7652, is_nashik_priority: true },
  { name: 'Dhruv Nagar', subtitle: 'Gangapur Road • Nashik City', latitude: 20.0110, longitude: 73.7495, is_nashik_priority: true },
  { name: 'Shivaji Nagar', subtitle: 'Satpur • Nashik City', latitude: 20.0040, longitude: 73.7480, is_nashik_priority: true },
  { name: 'Shramik Nagar', subtitle: 'Satpur • Nashik City', latitude: 20.0005, longitude: 73.7455, is_nashik_priority: true },
  { name: 'Ashok Nagar (Satpur)', subtitle: 'Satpur MIDC • Nashik City', latitude: 20.0020, longitude: 73.7435, is_nashik_priority: true },
  { name: 'Ashok Police Chowk', subtitle: 'Satpur • Nashik City', latitude: 19.9985, longitude: 73.7405, is_nashik_priority: true },
  { name: 'Satpur Colony', subtitle: 'Satpur • Nashik City', latitude: 19.9965, longitude: 73.7365, is_nashik_priority: true },
  { name: 'Satpur MIDC (ABB Circle)', subtitle: 'Trimbak Rd / Satpur • Nashik City', latitude: 19.9942, longitude: 73.7330, is_nashik_priority: true },
  { name: 'Pappaya Stop (Trimbak Rd)', subtitle: 'Satpur Link • Nashik City', latitude: 19.9908, longitude: 73.7440, is_nashik_priority: true },
  { name: 'ITI Signal (Trimbak Rd)', subtitle: 'Satpur-CIDCO Rd • Nashik City', latitude: 19.9852, longitude: 73.7485, is_nashik_priority: true },
  { name: 'Gangapur Road (Jehan Circle)', subtitle: 'Gangapur Road • Nashik City', latitude: 20.0145, longitude: 73.7580, is_nashik_priority: true },
  { name: 'Pumping Station Road', subtitle: 'Gangapur Road • Nashik City', latitude: 20.0168, longitude: 73.7455, is_nashik_priority: true },
  { name: 'Serene Meadows', subtitle: 'Gangapur Road • Nashik City', latitude: 20.0175, longitude: 73.7365, is_nashik_priority: true },
  { name: 'College Road (BYK / HPT)', subtitle: 'Canada Corner • Nashik City', latitude: 20.0062, longitude: 73.7664, is_nashik_priority: true },
  { name: 'Canada Corner', subtitle: 'Sharanpur Road • Nashik City', latitude: 20.0022, longitude: 73.7712, is_nashik_priority: true },
  { name: 'MVP Campus (Gangapur Rd)', subtitle: 'Adgaon / Gangapur • Nashik City', latitude: 20.0102, longitude: 73.7735, is_nashik_priority: true },

  // Central Nashik
  { name: 'CBS (Central Bus Stand)', subtitle: 'Shalimar • Nashik City', latitude: 19.9975, longitude: 73.7898, is_nashik_priority: true },
  { name: 'Shalimar Chowk', subtitle: 'Central Nashik • Nashik City', latitude: 19.9998, longitude: 73.7905, is_nashik_priority: true },
  { name: 'Ashok Stambh', subtitle: 'Raviwar Karanja • Nashik City', latitude: 20.0063, longitude: 73.7878, is_nashik_priority: true },
  { name: 'Raviwar Karanja', subtitle: 'Old Nashik • Nashik City', latitude: 20.0052, longitude: 73.7908, is_nashik_priority: true },
  { name: 'Mahamarg Bus Stand', subtitle: 'Mumbai Naka • Nashik City', latitude: 19.9918, longitude: 73.7848, is_nashik_priority: true },
  { name: 'Mumbai Naka', subtitle: 'Central Nashik • Nashik City', latitude: 19.9892, longitude: 73.7852, is_nashik_priority: true },
  { name: 'Dwarka Circle', subtitle: 'Mumbai-Agra Hwy • Nashik City', latitude: 19.9905, longitude: 73.7995, is_nashik_priority: true },
  { name: 'Kalika Mandir', subtitle: 'Mumbai Naka • Nashik City', latitude: 19.9858, longitude: 73.7875, is_nashik_priority: true },
  { name: 'Tidke Colony', subtitle: 'Central Nashik • Nashik City', latitude: 19.9920, longitude: 73.7775, is_nashik_priority: true },
  { name: 'Govind Nagar', subtitle: 'Mumbai-Agra Hwy • Nashik City', latitude: 19.9845, longitude: 73.7755, is_nashik_priority: true },
  { name: 'Sharanpur Road', subtitle: 'Police Parade Ground • Nashik City', latitude: 19.9995, longitude: 73.7778, is_nashik_priority: true },
  { name: 'Pandit Colony', subtitle: 'Gangapur Rd • Nashik City', latitude: 20.0050, longitude: 73.7755, is_nashik_priority: true },

  // CIDCO, Ambad & Indira Nagar
  { name: 'CIDCO (Trimurti Chowk)', subtitle: 'CIDCO • Nashik City', latitude: 19.9675, longitude: 73.7535, is_nashik_priority: true },
  { name: 'Pawan Nagar', subtitle: 'CIDCO • Nashik City', latitude: 19.9628, longitude: 73.7510, is_nashik_priority: true },
  { name: 'Uttam Nagar', subtitle: 'CIDCO • Nashik City', latitude: 19.9585, longitude: 73.7565, is_nashik_priority: true },
  { name: 'Kamatwade', subtitle: 'CIDCO North • Nashik City', latitude: 19.9742, longitude: 73.7455, is_nashik_priority: true },
  { name: 'Morwadi', subtitle: 'Ambad Link • Nashik City', latitude: 19.9620, longitude: 73.7605, is_nashik_priority: true },
  { name: 'Lekha Nagar', subtitle: 'CIDCO • Nashik City', latitude: 19.9690, longitude: 73.7662, is_nashik_priority: true },
  { name: 'Ambad MIDC (Garware Point)', subtitle: 'Ambad • Nashik City', latitude: 19.9462, longitude: 73.7445, is_nashik_priority: true },
  { name: 'XLO Point (Ambad MIDC)', subtitle: 'Ambad • Nashik City', latitude: 19.9420, longitude: 73.7365, is_nashik_priority: true },
  { name: 'Pathardi Phata (Ambad)', subtitle: 'Mumbai-Agra Hwy • Nashik City', latitude: 19.9455, longitude: 73.7615, is_nashik_priority: true },
  { name: 'Indira Nagar', subtitle: 'South Nashik • Nashik City', latitude: 19.9698, longitude: 73.7795, is_nashik_priority: true },
  { name: 'Rajiv Nagar', subtitle: 'Indira Nagar • Nashik City', latitude: 19.9648, longitude: 73.7825, is_nashik_priority: true },
  { name: 'Rane Nagar', subtitle: 'Indira Nagar Link • Nashik City', latitude: 19.9722, longitude: 73.7695, is_nashik_priority: true },

  // Panchavati, Makhmalabad & Adgaon
  { name: 'Panchavati (Nimani Bus Stand)', subtitle: 'Panchavati • Nashik City', latitude: 20.0110, longitude: 73.7960, is_nashik_priority: true },
  { name: 'Ramkund (Panchavati)', subtitle: 'Godavari Ghat • Nashik City', latitude: 20.0085, longitude: 73.7920, is_nashik_priority: true },
  { name: 'Panchavati Karanja', subtitle: 'Panchavati • Nashik City', latitude: 20.0122, longitude: 73.7918, is_nashik_priority: true },
  { name: 'KK Wagh College (Amrutdham)', subtitle: 'Panchavati / Adgaon • Nashik City', latitude: 20.0138, longitude: 73.8222, is_nashik_priority: true },
  { name: 'Adgaon Naka', subtitle: 'Mumbai-Agra Hwy • Nashik City', latitude: 20.0255, longitude: 73.8330, is_nashik_priority: true },
  { name: 'Mhasrul', subtitle: 'Dindori Rd • Nashik City', latitude: 20.0365, longitude: 73.8050, is_nashik_priority: true },
  { name: 'Meri Colony', subtitle: 'Dindori Rd • Nashik City', latitude: 20.0245, longitude: 73.8005, is_nashik_priority: true },
  { name: 'Makhmalabad', subtitle: 'Panchavati North • Nashik City', latitude: 20.0308, longitude: 73.7815, is_nashik_priority: true },
  { name: 'Takli Phata', subtitle: 'Pune Rd • Nashik City', latitude: 19.9795, longitude: 73.8165, is_nashik_priority: true },

  // Nashik Road, Upnagar & Deolali
  { name: 'Nashik Road Railway Station', subtitle: 'Nashik Road • Nashik City', latitude: 19.9482, longitude: 73.8421, is_nashik_priority: true },
  { name: 'Bytco Point (Nashik Road)', subtitle: 'Nashik-Pune Hwy • Nashik City', latitude: 19.9554, longitude: 73.8355, is_nashik_priority: true },
  { name: 'Muktidham Mandir', subtitle: 'Nashik Road • Nashik City', latitude: 19.9522, longitude: 73.8408, is_nashik_priority: true },
  { name: 'Upnagar', subtitle: 'Nashik-Pune Rd • Nashik City', latitude: 19.9688, longitude: 73.8240, is_nashik_priority: true },
  { name: 'Jail Road', subtitle: 'Nashik Road • Nashik City', latitude: 19.9625, longitude: 73.8370, is_nashik_priority: true },
  { name: 'Sinnar Phata (Nashik Rd)', subtitle: 'Nashik Road • Nashik City', latitude: 19.9395, longitude: 73.8542, is_nashik_priority: true },
  { name: 'Deolali Camp', subtitle: 'Deolali • Nashik District', latitude: 19.9278, longitude: 73.8270, is_nashik_priority: true },
  { name: 'Bhagur', subtitle: 'Deolali South • Nashik District', latitude: 19.8950, longitude: 73.8295, is_nashik_priority: true },

  // Nashik District Towns & Major Highways
  { name: 'Ozar Airport (HAL Township)', subtitle: 'Ozar • Nashik District', latitude: 20.1194, longitude: 73.9136, is_nashik_priority: true },
  { name: 'Sinnar Bus Stand', subtitle: 'Sinnar • Nashik District', latitude: 19.8456, longitude: 73.9986, is_nashik_priority: true },
  { name: 'Niphad', subtitle: 'Niphad Taluka • Nashik District', latitude: 20.0725, longitude: 74.1068, is_nashik_priority: true },
  { name: 'Dindori', subtitle: 'Dindori Taluka • Nashik District', latitude: 20.2035, longitude: 73.8380, is_nashik_priority: true },
  { name: 'Vani', subtitle: 'Dindori-Kalwan Rd • Nashik District', latitude: 20.3302, longitude: 73.8890, is_nashik_priority: true },
  { name: 'Pimpalgaon Baswant', subtitle: 'NH-3 Corridor • Nashik District', latitude: 20.1680, longitude: 73.9920, is_nashik_priority: true },
  { name: 'Ghoti', subtitle: 'Mumbai-Nashik Hwy • Nashik District', latitude: 19.7205, longitude: 73.6195, is_nashik_priority: true },
  { name: 'Igatpuri Railway Station', subtitle: 'Igatpuri • Nashik District', latitude: 19.6967, longitude: 73.5625, is_nashik_priority: true },
  { name: 'Lasalgaon', subtitle: 'Lasalgaon • Nashik District', latitude: 20.1419, longitude: 74.2297, is_nashik_priority: true },
  { name: 'Chandwad', subtitle: 'NH-3 • Nashik District', latitude: 20.3260, longitude: 74.2442, is_nashik_priority: true },
  { name: 'Kalwan', subtitle: 'Kalwan Taluka • Nashik District', latitude: 20.4910, longitude: 74.0270, is_nashik_priority: true },
  { name: 'Satana', subtitle: 'Baglan • Nashik District', latitude: 20.5945, longitude: 74.2055, is_nashik_priority: true },
  { name: 'Yeola', subtitle: 'Yeola Taluka • Nashik District', latitude: 20.0422, longitude: 74.4892, is_nashik_priority: true },
  { name: 'Manmad Junction', subtitle: 'Manmad • Nashik District', latitude: 20.2551, longitude: 74.4384, is_nashik_priority: true },
  { name: 'Malegaon Camp', subtitle: 'Malegaon • Nashik District', latitude: 20.5579, longitude: 74.5089, is_nashik_priority: true },
];

export function getNearbyNashikLandmarks(
  latitude: number,
  longitude: number,
  limit = 10
): NashikLandmarkSuggestion[] {
  return [...CURATED_NASHIK_LANDMARKS]
    .sort((a, b) => {
      const da = Math.hypot(a.latitude - latitude, a.longitude - longitude);
      const db = Math.hypot(b.latitude - latitude, b.longitude - longitude);
      return da - db;
    })
    .slice(0, limit);
}

export async function fetchNearbyNashikLandmarks(
  latitude: number,
  longitude: number,
  limit = 10
): Promise<NashikLandmarkSuggestion[]> {
  const local = getNearbyNashikLandmarks(latitude, longitude, Math.min(limit, 6));
  const combined = [...local];
  try {
    const res = await api.get<NashikLandmarkSuggestion[]>('/routes/landmarks/nearby', {
      params: { lat: latitude, lng: longitude },
    });
    const remote = Array.isArray(res.data) ? res.data : [];
    for (const item of remote) {
      const dup = combined.some(
        (existing) =>
          existing.name.toLowerCase() === item.name.toLowerCase() ||
          (Math.abs(existing.latitude - item.latitude) < 0.0008 &&
            Math.abs(existing.longitude - item.longitude) < 0.0008)
      );
      if (!dup) combined.push(item);
    }
  } catch {
    // Fallback gracefully to local nearby curated Nashik landmarks.
  }
  return combined.slice(0, limit);
}

export async function searchNashikLandmarks(rawQuery: string): Promise<NashikLandmarkSuggestion[]> {
  const q = rawQuery.trim();
  if (!q) {
    return CURATED_NASHIK_LANDMARKS.slice(0, 10);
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
  return combined.slice(0, 14);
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
