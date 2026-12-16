import { GuestPage } from './pages/GuestPage';
import { HostPage } from './pages/HostPage';

export function App() {
  const isGuest = window.location.pathname.startsWith('/guest');
  return isGuest ? <GuestPage /> : <HostPage />;
}
