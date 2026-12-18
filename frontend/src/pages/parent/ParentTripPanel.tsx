import { useEffect, useState } from 'react';
import { doc, onSnapshot } from 'firebase/firestore';
import { Link } from 'react-router-dom';
import { auth, db } from '@/lib/firebase';
import { observeBusTrip, type TripPanelState } from '@/lib/parentTrip';

interface Props {
  busId: string;
  studentId: string;
  parentId: string;
}

export function ParentTripPanel({ busId, studentId, parentId }: Props) {
  const [state, setState] = useState<TripPanelState>({ kind: 'loading' });
  const [attempt, setAttempt] = useState(0);

  useEffect(() => {
    let closed = false;
    let unsubscribe: (() => void) | undefined;
    setState({ kind: 'loading' });
    void auth.authStateReady().then(() => {
      if (closed) return;
      if (auth.currentUser?.uid !== parentId) throw new Error('Parent session changed');
      unsubscribe = observeBusTrip(busId, (collection, id, next, failed) =>
        onSnapshot(doc(db, collection, id), { includeMetadataChanges: true },
          snap => next(snap.data(), snap.metadata.fromCache), failed), setState);
    }).catch(() => { if (!closed) setState({ kind: 'error' }); });
    return () => { closed = true; unsubscribe?.(); };
  }, [busId, parentId, attempt]);

  return (
    <section aria-label="Trip details" className="rounded-xl bg-gray-50 p-4 text-sm dark:bg-gray-700/30">
      {state.kind === 'loading' && <p>Checking trip status…</p>}
      {state.kind === 'offline' && <p>Waiting for a connection to check this bus.</p>}
      {state.kind === 'empty' && <p>No trip has been reported for this bus yet.</p>}
      {state.kind === 'error' && <p>Trip status unavailable. <button className="underline" onClick={() => setAttempt(n => n + 1)}>Retry</button></p>}
      {state.kind === 'trip' && <>
        <p className="font-semibold">{state.reported || state.cached ? 'Last reported: ' : ''}{state.summary.status === 'completed' ? 'Trip completed' : 'Trip in progress'}</p>
        {state.cached && <p className="text-xs">Showing saved information.</p>}
        {state.summary.startedAt && <p>Started {new Date(state.summary.startedAt).toLocaleString()}</p>}
        {state.summary.endedAt && <p>Ended {new Date(state.summary.endedAt).toLocaleString()}</p>}
        {state.summary.status === 'in_progress' && <Link className="mt-2 inline-block font-semibold underline" to={'/parent/tracking?child=' + encodeURIComponent(studentId)}>Open bus map</Link>}
      </>}
    </section>
  );
}
