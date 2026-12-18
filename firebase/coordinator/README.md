# Roll out coordinator route collection

1. Back up the SQL database. From `backend/` run `python migrate_coordinators.py` with the same database environment as the API. This adds the coordinator role on PostgreSQL and creates the assignment and review tables.
2. Merge the `coordinator_views` match block from `firestore.rules` into the active rules. The provided file covers this feature only. Deploy the merged rules together with the existing driver and parent rules. Check overlapping wildcard grants and ensure ordinary clients cannot write coordinator views, change roles, or start a driver trip with a coordinator identity.
3. Deploy the updated backend and admin frontend. The API needs its existing Firebase service-account configuration for account mirroring and submission reads. Install the updated mobile build.
4. In Admin → Users, add a Bus Coordinator and choose the assigned bus. Once mirrored, sign in on the phone. Under Bus, open Live Route Builder, name the route, capture each stop while parked, review order and submit.
5. In Admin → Routes & Bus Stops, refresh Routes awaiting approval. Expand the proposal and approve and assign it to the displayed bus, or reject it. The existing daily driver receives the assignment through the Firebase mirror.
6. On a test phone check precise GPS, rejected submissions, sign-in with both roles, and starting a driver trip on the approved route before releasing to schools.

The emulator config is dedicated to testing the rule addition using a demo project.
