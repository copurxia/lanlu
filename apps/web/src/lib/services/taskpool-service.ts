import { Task, TaskPageResult } from '@/types/task';
import { api, getApiUrl } from '@/lib/api';
import { buildQueryParams, parseApiPayload } from '@/lib/utils/api-utils';
import {
  formatFileSize as formatFileSizeValue,
  formatTaskDuration as formatTaskDurationValue,
  getPriorityColor as getPriorityColorValue,
  getPriorityLabel as getPriorityLabelValue,
  getStatusColor as getStatusColorValue,
  getStatusLabel as getStatusLabelValue,
  getTaskTypeColor as getTaskTypeColorValue,
  getTaskTypeLabel as getTaskTypeLabelValue,
  getTriggerSourceLabel as getTriggerSourceLabelValue,
  isTerminalStatus,
  normalizeTask,
  parseTaskParameters as parseTaskParametersValue,
  parseTaskListStreamPayload,
  parseTaskStreamPayload,
  readNumber,
  type TaskListStreamPayload,
  type TaskRecord,
  type TaskStreamPayload,
} from './taskpool-service-utils';

export type { TaskListStreamPayload, TaskStreamPayload } from './taskpool-service-utils';

type TaskListSubscriptionOptions = {
  page?: number;
  pageSize?: number;
  status?: string;
};

type TaskListStreamHandlers = {
  onTasks?: (page: TaskPageResult, payload: TaskListStreamPayload) => void;
  onError?: (error: Error) => void;
  onOpen?: () => void;
};

type TaskStreamHandlers = {
  onTask?: (task: Task, payload: TaskStreamPayload) => void;
  onDone?: (task: Task, payload: TaskStreamPayload) => void;
  onError?: (error: Error) => void;
  onOpen?: () => void;
};

type WaitTaskOptions = {
  timeoutMs?: number;
  onUpdate?: (task: Task, meta: { transport: 'sse'; log?: string; payload?: TaskStreamPayload }) => void;
};

/**
 * TaskPool Service - 使用新的 TaskPool API
 */
export class TaskPoolService {
  private static BASE_URL = '/api/admin/taskpool';

  /**
   * Subscribe task list updates from SSE endpoint.
   */
  static subscribeTaskList(
    options: TaskListSubscriptionOptions = {},
    handlers: TaskListStreamHandlers = {}
  ): () => void {
    if (typeof window === 'undefined' || typeof EventSource === 'undefined') {
      handlers.onError?.(new Error('EventSource is not available'));
      return () => {};
    }

    const page = options.page ?? 1;
    const pageSize = options.pageSize ?? 10;
    const qs = buildQueryParams({
      page: String(page),
      pageSize: String(pageSize),
    });
    if (options.status && options.status !== 'all') {
      qs.set('status', options.status);
    }

    const streamPath = `${this.BASE_URL}/tasks?${qs.toString()}`;
    const streamUrl = getApiUrl(streamPath) || streamPath;
    const source = new EventSource(streamUrl, { withCredentials: true });
    let closed = false;

    const onPayload = (event: MessageEvent) => {
      const parsed = parseTaskListStreamPayload(event.data);
      if (!parsed) return;

      handlers.onTasks?.(parsed.page, { ...parsed, event: event.type });
    };

    source.onopen = () => {
      if (closed) return;
      handlers.onOpen?.();
    };

    source.addEventListener('snapshot', (event) => {
      if (closed) return;
      onPayload(event as MessageEvent);
    });
    source.addEventListener('tasks', (event) => {
      if (closed) return;
      onPayload(event as MessageEvent);
    });
    source.addEventListener('ping', () => {});

    source.onerror = () => {
      if (closed) return;
      handlers.onError?.(new Error('Task list stream disconnected'));
    };

    return () => {
      closed = true;
      source.close();
    };
  }

  /**
   * Get task by ID
   */
  static async getTaskById(id: number): Promise<Task> {
    try {
      const response = await api.get(`${this.BASE_URL}/${id}`);

      if (response.success) {
        return normalizeTask(parseApiPayload<TaskRecord>(response.data, {}));
      } else {
        throw new Error(response.error || 'Failed to fetch task');
      }
    } catch (error) {
      console.error('Error fetching task:', error);
      throw error;
    }
  }

  /**
   * Subscribe task updates from SSE endpoint.
   */
  static subscribeTask(taskId: number, handlers: TaskStreamHandlers = {}): () => void {
    if (typeof window === 'undefined' || typeof EventSource === 'undefined') {
      handlers.onError?.(new Error('EventSource is not available'));
      return () => {};
    }

    const streamPath = `${this.BASE_URL}/${taskId}/stream`;
    const streamUrl = getApiUrl(streamPath) || streamPath;
    const source = new EventSource(streamUrl, { withCredentials: true });
    let closed = false;

    const onPayload = (event: MessageEvent, forceDone: boolean = false) => {
      const parsed = parseTaskStreamPayload(event.data);
      if (!parsed) return;

      const payload = { ...parsed, event: event.type };
      handlers.onTask?.(parsed.task, payload);
      if (forceDone || isTerminalStatus(parsed.task.status)) {
        handlers.onDone?.(parsed.task, payload);
        closed = true;
        source.close();
      }
    };

    source.onopen = () => {
      if (closed) return;
      handlers.onOpen?.();
    };

    source.addEventListener('snapshot', (event) => {
      if (closed) return;
      onPayload(event as MessageEvent, false);
    });
    source.addEventListener('task', (event) => {
      if (closed) return;
      onPayload(event as MessageEvent, false);
    });
    source.addEventListener('done', (event) => {
      if (closed) return;
      onPayload(event as MessageEvent, true);
    });
    // Keep event source alive; no-op by design.
    source.addEventListener('ping', () => {});

    source.onerror = () => {
      if (closed) return;
      handlers.onError?.(new Error(`Task stream disconnected: ${taskId}`));
    };

    return () => {
      closed = true;
      source.close();
    };
  }

  /**
   * Wait task to reach terminal status using SSE only.
   */
  static async waitForTaskTerminal(taskId: number, options: WaitTaskOptions = {}): Promise<Task> {
    const timeoutMs = options.timeoutMs ?? 10 * 60 * 1000;

    if (typeof window === 'undefined' || typeof EventSource === 'undefined') {
      throw new Error('EventSource is not available');
    }

    return await new Promise<Task>((resolve, reject) => {
      let settled = false;
      let resolvingTerminal = false;
      let unsubscribe: () => void = () => {};
      let timeoutHandle: ReturnType<typeof setTimeout> | null = null;
      let lastLog: string | undefined;
      let lastPayload: TaskStreamPayload | undefined;

      const finish = (task: Task) => {
        if (settled) return;
        settled = true;
        if (timeoutHandle) clearTimeout(timeoutHandle);
        unsubscribe();
        resolve(task);
      };

      const loadLatestTerminalTask = async (fallbackTask: Task): Promise<Task> => {
        try {
          const latestTask = await this.getTaskById(taskId);
          if (isTerminalStatus(latestTask.status)) {
            return latestTask;
          }
        } catch (error) {
          console.warn(`Failed to hydrate terminal task ${taskId}:`, error);
        }
        return fallbackTask;
      };

      const finishWithLatestTask = async (fallbackTask: Task) => {
        if (settled || resolvingTerminal) return;
        resolvingTerminal = true;
        const latestTask = await loadLatestTerminalTask(fallbackTask);
        options.onUpdate?.(latestTask, { transport: 'sse', log: lastLog, payload: lastPayload });
        finish(latestTask);
      };

      const recoverFromDisconnect = async () => {
        if (settled || resolvingTerminal) return;
        const latestTask = await loadLatestTerminalTask({
          id: taskId,
          name: '',
          status: 'running',
          progress: 0,
          message: '',
          phase: 'executing',
          taskType: '',
          pluginNamespace: '',
          parameters: {},
          result: '',
          createdAt: '',
          startedAt: '',
          completedAt: '',
          priority: 50,
          groupId: '',
          timeoutAt: '',
          triggerSource: ''
        });

        if (isTerminalStatus(latestTask.status)) {
          await finishWithLatestTask(latestTask);
        }
      };

      unsubscribe = this.subscribeTask(taskId, {
        onTask: (task, payload) => {
          lastPayload = payload;
          lastLog = payload.logDelta ?? payload.logTail ?? payload.log;
          options.onUpdate?.(task, { transport: 'sse', log: lastLog, payload });
          if (isTerminalStatus(task.status)) {
            void finishWithLatestTask(task);
          }
        },
        onDone: (task, payload) => {
          lastPayload = payload;
          lastLog = payload.logDelta ?? payload.logTail ?? payload.log;
          void finishWithLatestTask(task);
        },
        onError: () => {
          void recoverFromDisconnect();
        },
      });

      timeoutHandle = setTimeout(() => {
        if (settled) return;
        settled = true;
        unsubscribe();
        reject(new Error(`Task ${taskId} timeout`));
      }, timeoutMs);
    });
  }

  /**
   * Cancel a task
   */
  static async cancelTask(id: number): Promise<boolean> {
    try {
      const response = await api.post(`${this.BASE_URL}/${id}/cancel`);

      if (response.success) {
        return true;
      } else {
        throw new Error(response.error || 'Failed to cancel task');
      }
    } catch (error) {
      console.error('Error cancelling task:', error);
      return false;
    }
  }

  /**
   * Retry a failed task
   */
  static async retryTask(id: number): Promise<{ success: boolean; new_task_id?: number }> {
    try {
      const response = await api.post(`${this.BASE_URL}/${id}/retry`);

      if (response.success) {
        const data = parseApiPayload<TaskRecord>(response.data, {});
        return {
          success: true,
          new_task_id: readNumber(data, 'new_task_id')
        };
      } else {
        throw new Error(response.error || 'Failed to retry task');
      }
    } catch (error) {
      console.error('Error retrying task:', error);
      return { success: false };
    }
  }

  /**
   * Respond to a running task rpc select request.
   */
  static async respondRpcSelect(taskId: number, requestId: string, selectedIndex: number): Promise<boolean> {
    try {
      const response = await api.post(`${this.BASE_URL}/${taskId}/rpc/select`, {
        request_id: requestId,
        selected_index: selectedIndex,
      });
      return !!response.success;
    } catch (error) {
      console.error('Error responding rpc select:', error);
      return false;
    }
  }

  static async abortRpcSelect(taskId: number, requestId: string): Promise<boolean> {
    try {
      const response = await api.post(`${this.BASE_URL}/${taskId}/rpc/select`, {
        request_id: requestId,
        abort: 1,
      });
      return !!response.success;
    } catch (error) {
      console.error('Error aborting rpc select:', error);
      return false;
    }
  }

  static getStatusColor(status: string): string {
    return getStatusColorValue(status);
  }

  static getTaskTypeColor(taskType: string): string {
    return getTaskTypeColorValue(taskType);
  }

  static getTaskTypeLabel(taskType: string): string {
    return getTaskTypeLabelValue(taskType);
  }

  static getStatusLabel(status: string, t?: (key: string) => string): string {
    return getStatusLabelValue(status, t);
  }

  static formatTaskDuration(startTime: string, endTime: string): string {
    return formatTaskDurationValue(startTime, endTime);
  }

  static parseTaskParameters(parameters: unknown): Record<string, unknown> {
    return parseTaskParametersValue(parameters);
  }

  static formatFileSize(bytes: number): string {
    return formatFileSizeValue(bytes);
  }

  static getPriorityLabel(priority: number): string {
    return getPriorityLabelValue(priority);
  }

  static getPriorityColor(priority: number): string {
    return getPriorityColorValue(priority);
  }

  static getTriggerSourceLabel(source: string): string {
    return getTriggerSourceLabelValue(source);
  }
}
