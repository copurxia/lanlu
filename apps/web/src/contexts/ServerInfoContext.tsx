import { createContext, createSignal, createTrackedEffect, onSettled, useContext, type ParentComponent } from 'solid-js';
import { ServerInfo } from '@/types/server';
import { ArchiveService } from '@/lib/services/archive-service';
import { extractApiError } from '@/lib/utils/api-utils';

interface ServerInfoContextType {
  serverInfo: ServerInfo | null;
  serverName: string;
  loading: boolean;
  error: string | null;
  refresh: () => Promise<void>;
}

const DEFAULT_SERVER_NAME = 'Lanlu';
const ServerInfoContext = createContext<ServerInfoContextType | undefined>(undefined);

export const ServerInfoProvider: ParentComponent = (props) => {
  const [serverInfo, setServerInfo] = createSignal<ServerInfo | null>(null);
  const [loading, setLoading] = createSignal(true);
  const [error, setError] = createSignal<string | null>(null);

  const fetchServerInfo = async (options?: { force?: boolean }) => {
    try {
      setLoading(true);
      setError(null);
      const info = await ArchiveService.getServerInfo(options);
      setServerInfo(info);
    } catch (err) {
      setError(extractApiError(err, 'Failed to fetch server info'));
    } finally {
      setLoading(false);
    }
  };

  createTrackedEffect(() => {
    const name = serverInfo()?.name || DEFAULT_SERVER_NAME;
    if (typeof document !== 'undefined') document.title = name;
  });

  onSettled(() => {
    const cached = ArchiveService.getCachedServerInfo();
    if (cached) {
      setServerInfo(cached);
      setLoading(false);
    }
    void fetchServerInfo();
  });

  const value: ServerInfoContextType = {
    get serverInfo() {
      return serverInfo();
    },
    get serverName() {
      return serverInfo()?.name || DEFAULT_SERVER_NAME;
    },
    get loading() {
      return loading();
    },
    get error() {
      return error();
    },
    refresh: () => fetchServerInfo({ force: true }),
  };

  return <ServerInfoContext value={value}>{props.children}</ServerInfoContext>;
};

export function useServerInfo() {
  const context = useContext(ServerInfoContext);
  if (context === undefined) {
    throw new Error('useServerInfo must be used within a ServerInfoProvider');
  }
  return context;
}
