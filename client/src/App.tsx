import { GuestPage } from './pages/GuestPage';
import { HostPage } from './pages/HostPage';
import { LandingPage } from './pages/LandingPage';

export function App() {
  const pathname = window.location.pathname;
  if (pathname.startsWith('/guest')) {
    return <GuestPage />;
  }
  if (pathname.startsWith('/host')) {
    return <HostPage />;
  }
  return <LandingPage />;
}
