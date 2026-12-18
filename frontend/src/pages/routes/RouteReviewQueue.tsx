import { useMutation, useQuery, useQueryClient } from '@tanstack/react-query';
import { useState } from 'react';
import api from '@/lib/api';
import { useAuthStore } from '@/stores/authStore';

interface Submission {
  submission_id: string; coordinator_id: string; creator: string; bus_number: string; name: string;
  stops: Array<{ name: string; latitude: number; longitude: number }>;
}

export function RouteReviewQueue() {
  const user = useAuthStore(s => s.user);
  const cache = useQueryClient();
  const [message, setMessage] = useState('');
  const queue = useQuery({
    queryKey: ['route-reviews', user?.id], enabled: !!user,
    queryFn: async () => (await api.get<Submission[]>('/route-reviews')).data,
  });
  const review = useMutation({
    mutationFn: ({ item, decision }: { item: Submission; decision: 'approve' | 'reject' }) =>
      api.post('/route-reviews/' + item.coordinator_id + '/' + item.submission_id + '/' + decision),
    onSuccess: (_, { item, decision }) => {
      setMessage(decision === 'approve' ? item.name + ' assigned to bus ' + item.bus_number : 'Submission rejected.');
      for (const key of ['route-reviews', 'routes', 'buses', 'stops-all']) void cache.invalidateQueries({ queryKey: [key] });
    },
    onError: () => setMessage('Review could not be saved. Refresh and try again.'),
  });

  return <section className="space-y-3 rounded-xl border p-4">
    <div className="flex justify-between"><h2 className="font-bold">Routes awaiting approval</h2>
      <button disabled={queue.isFetching} onClick={() => void queue.refetch()}>Refresh</button></div>
    <p role="status">{message}</p>
    {queue.isError ? <p>Could not load submissions.</p> : queue.isLoading ? <p>Loading submissions…</p>
      : !queue.data?.length && <p>No routes awaiting approval.</p>}
    {queue.data?.map(item => <details key={item.coordinator_id + item.submission_id} className="rounded-lg border p-3">
      <summary>{item.name} · Bus {item.bus_number} · {item.creator}</summary>
      <ol className="my-3 list-inside list-decimal">{item.stops.map((s, i) =>
        <li key={i}>{s.name} ({s.latitude.toFixed(5)}, {s.longitude.toFixed(5)})</li>)}</ol>
      <button disabled={review.isPending} className="rounded-lg bg-brand-500 px-3 py-2 text-white"
        onClick={() => review.mutate({ item, decision: 'approve' })}>Approve and assign to bus {item.bus_number}</button>
      <button disabled={review.isPending} className="ml-4" onClick={() => review.mutate({ item, decision: 'reject' })}>Reject</button>
    </details>)}
  </section>;
}
