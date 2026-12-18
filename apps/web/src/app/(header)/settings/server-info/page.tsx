import { onSettled } from 'solid-js';
import { useNavigate } from '@solidjs/router';

export default function ServerInfoRedirectPage() {
  const navigate = useNavigate();
  onSettled(() => {
    navigate('/settings/stats', { replace: true });
  });
  return null;
}
