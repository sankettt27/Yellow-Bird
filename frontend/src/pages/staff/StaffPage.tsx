/**
 * Staff Directory Page — replaces legacy Parents directory in Admin Portal.
 */

import { RiderDirectoryPage } from '@/components/riders/RiderDirectoryPage';

export function StaffPage() {
  return <RiderDirectoryPage mode="staff" />;
}
