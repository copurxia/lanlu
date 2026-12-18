import { createContext, createSignal, onSettled, useContext, type ParentComponent } from 'solid-js';
import type { AuthUser } from '@/types/auth';
import { AuthService } from '@/lib/services/auth-service';
import { extractApiError } from '@/lib/utils/api-utils';

type AuthUserStatus = 'anonymous' | 'loading' | 'resolved' | 'error';

interface AuthContextType {
  token: string | null;
  user: AuthUser | null;
  isAuthenticated: boolean;
  userStatus: AuthUserStatus;
  login: (token?: string | null, user?: AuthUser | null) => void;
  logout: () => Promise<void>;
  refreshMe: () => Promise<void>;
  ensureMe: () => Promise<AuthUser | null>;
}

const AuthContext = createContext<AuthContextType | undefined>(undefined);

export const AuthProvider: ParentComponent = (props) => {
  const [token, setToken] = createSignal<string | null>(null);
  const [user, setUser] = createSignal<AuthUser | null>(null);
  const [userStatus, setUserStatus] = createSignal<AuthUserStatus>('loading');
  let meRequest: Promise<AuthUser | null> | null = null;

  const clearAuthState = () => {
    meRequest = null;
    setToken(null);
    setUser(null);
    setUserStatus('anonymous');
  };

  const fetchMe = async (force: boolean): Promise<AuthUser | null> => {
    if (!token() && userStatus() !== 'loading') {
      setUser(null);
      setUserStatus('anonymous');
      return null;
    }

    if (!force && user()) {
      return user();
    }

    if (meRequest) {
      return meRequest;
    }

    setUserStatus('loading');
    const request = (async () => {
      try {
        const me = await AuthService.me();
        const currentUser = me.data.user;
        setToken('cookie-session');
        setUser(currentUser);
        setUserStatus('resolved');
        return currentUser;
      } catch (e) {
        const status =
          typeof e === 'object' && e !== null && 'response' in e
            ? Number((e as { response?: { status?: unknown } }).response?.status)
            : Number((e as { status?: unknown })?.status);
        if (status === 401) {
          clearAuthState();
          return null;
        }
        setUserStatus('error');
        throw new Error(extractApiError(e, 'Failed to fetch current user'));
      } finally {
        meRequest = null;
      }
    })();

    meRequest = request;
    return request;
  };

  const login = (newToken?: string | null, newUser?: AuthUser | null) => {
    meRequest = null;
    setToken(newToken || 'cookie-session');
    if (newUser) {
      setUser(newUser);
      setUserStatus('resolved');
    } else {
      setUser(null);
      setUserStatus('loading');
      void fetchMe(true).catch(() => {});
    }
  };

  const logout = async () => {
    try {
      await AuthService.logout();
    } catch {
      // Ignore logout API errors and clear local state anyway.
    }
    clearAuthState();
    if (typeof window !== 'undefined') {
      window.location.href = '/login';
    }
  };

  const refreshMe = async () => {
    await fetchMe(true);
  };

  const ensureMe = async () => {
    return fetchMe(false);
  };

  onSettled(() => {
    const handleUnauthorized = () => {
      clearAuthState();
      const currentPath = window.location.pathname + window.location.search;
      const redirectParam = currentPath === '/' ? '' : '?redirect=' + encodeURIComponent(currentPath);
      window.location.href = '/login' + redirectParam;
    };
    window.addEventListener('auth:unauthorized', handleUnauthorized);

    void ensureMe().catch(() => {});

    return () => {
      window.removeEventListener('auth:unauthorized', handleUnauthorized);
    };
  });

  const value: AuthContextType = {
    get token() {
      return token();
    },
    get user() {
      return user();
    },
    get isAuthenticated() {
      return !!token();
    },
    get userStatus() {
      return userStatus();
    },
    login,
    logout,
    refreshMe,
    ensureMe,
  };

  return <AuthContext value={value}>{props.children}</AuthContext>;
};

export function useAuth() {
  const context = useContext(AuthContext);
  if (context === undefined) {
    throw new Error('useAuth must be used within an AuthProvider');
  }
  return context;
}
