import { Task, TaskPageResult } from '@/types/task';

export type TaskListStreamPayload = {
  page: TaskPageResult;
  event?: string;
  eventType?: string;
  version?: number;
};

export type TaskStreamPayload = {
  task: Task;
  event?: string;
  eventType?: string;
  log?: string;
  logTail?: string;
  logDelta?: string;
  logBytes?: number;
  mode?: 'snapshot' | 'delta' | string;
  version?: number;
};

export type TaskRecord = Record<string, unknown>;

export function isRecord(value: unknown): value is TaskRecord {
  return typeof value === 'object' && value !== null && !Array.isArray(value);
}

export function readString(record: TaskRecord, ...keys: string[]): string | undefined {
  for (const key of keys) {
    const value = record[key];
    if (typeof value === 'string') {
      return value;
    }
  }
  return undefined;
}

export function readNumber(record: TaskRecord, ...keys: string[]): number | undefined {
  for (const key of keys) {
    const value = record[key];
    if (typeof value === 'number' && Number.isFinite(value)) {
      return value;
    }
    if (typeof value === 'string' && value.trim() !== '') {
      const parsed = Number(value);
      if (Number.isFinite(parsed)) {
        return parsed;
      }
    }
  }
  return undefined;
}

export function readRecord(record: TaskRecord, key: string): TaskRecord | undefined {
  const value = record[key];
  return isRecord(value) ? value : undefined;
}

export function toTaskStatus(value: unknown): Task['status'] {
  switch (value) {
    case 'pending':
    case 'running':
    case 'waiting':
    case 'completed':
    case 'failed':
    case 'stopped':
      return value;
    default:
      return 'pending';
  }
}

export function parseTaskParameters(parameters: unknown): Record<string, unknown> {
  try {
    if (typeof parameters === 'string') {
      if (parameters.trim() === '') return {};
      const parsed = JSON.parse(parameters) as unknown;
      return isRecord(parsed) ? parsed : {};
    }
    if (isRecord(parameters)) {
      return parameters;
    }
    return {};
  } catch (error) {
    console.warn('Failed to parse task parameters:', error);
    return {};
  }
}

export function normalizeTask(task: unknown): Task {
  const record = isRecord(task) ? task : {};
  return {
    id: readNumber(record, 'id') ?? 0,
    name: readString(record, 'name') ?? '',
    status: toTaskStatus(record.status),
    progress: readNumber(record, 'progress') ?? 0,
    message: readString(record, 'message') ?? '',
    phase: readString(record, 'phase'),
    waitingReason: readString(record, 'waiting_reason', 'waitingReason'),
    activeKey: readString(record, 'active_key', 'activeKey'),
    taskType: readString(record, 'task_type', 'taskType') ?? '',
    pluginNamespace: readString(record, 'plugin_namespace', 'pluginNamespace') ?? '',
    parameters: parseTaskParameters(record.parameters),
    result: readString(record, 'result') ?? '',
    createdAt: readString(record, 'created_at', 'createdAt') ?? '',
    startedAt: readString(record, 'started_at', 'startedAt') ?? '',
    completedAt: readString(record, 'completed_at', 'completedAt') ?? '',
    priority: readNumber(record, 'priority') ?? 50,
    groupId: readString(record, 'group_id', 'groupId') ?? '',
    timeoutAt: readString(record, 'timeout_at', 'timeoutAt') ?? '',
    triggerSource: readString(record, 'trigger_source', 'triggerSource') ?? '',
  };
}

export function parseTaskStreamPayload(raw: unknown): TaskStreamPayload | null {
  if (typeof raw !== 'string' || raw.trim() === '') return null;

  try {
    const parsed = JSON.parse(raw) as unknown;
    if (!isRecord(parsed)) return null;

    const taskCandidate = readRecord(parsed, 'task') ?? parsed;
    if (!isRecord(taskCandidate)) return null;

    const task = normalizeTask(taskCandidate);
    const stream = readRecord(parsed, 'stream');
    const log = readString(parsed, 'log');
    const logTail =
      readString(stream ?? {}, 'log_tail') ?? readString(parsed, 'log_tail');
    const logDelta =
      readString(stream ?? {}, 'log_delta') ?? readString(parsed, 'log_delta');
    const logBytes =
      readNumber(stream ?? {}, 'log_bytes') ?? readNumber(parsed, 'log_bytes');
    const mode = readString(stream ?? {}, 'mode') ?? readString(parsed, 'mode');
    const version = readNumber(parsed, 'v');
    const eventType = readString(parsed, 'event_type');

    return { task, eventType, log, logTail, logDelta, logBytes, mode, version };
  } catch {
    return null;
  }
}

export function parseTaskListStreamPayload(raw: unknown): TaskListStreamPayload | null {
  if (typeof raw !== 'string' || raw.trim() === '') return null;

  try {
    const parsed = JSON.parse(raw) as unknown;
    if (!isRecord(parsed)) return null;

    const pageCandidate = readRecord(parsed, 'data') ?? parsed;
    if (!isRecord(pageCandidate)) return null;

    const tasks = Array.isArray(pageCandidate.tasks)
      ? pageCandidate.tasks.map((task) => normalizeTask(task))
      : [];

    const page: TaskPageResult = {
      tasks,
      total: readNumber(pageCandidate, 'total') ?? 0,
      totalAll: readNumber(pageCandidate, 'totalAll'),
      page: readNumber(pageCandidate, 'page') ?? 1,
      pageSize: readNumber(pageCandidate, 'pageSize') ?? 10,
      totalPages: readNumber(pageCandidate, 'totalPages') ?? 0,
    };

    return {
      page,
      eventType: readString(parsed, 'event_type'),
      version: readNumber(parsed, 'v'),
    };
  } catch {
    return null;
  }
}

export function isTerminalStatus(status: string): boolean {
  return status === 'completed' || status === 'failed' || status === 'stopped';
}

export function formatTaskDuration(startTime: string, endTime: string): string {
  if (!startTime || !endTime) return '-';

  const start = new Date(startTime);
  const end = new Date(endTime);
  const duration = end.getTime() - start.getTime();

  if (duration < 1000) return `${duration}ms`;
  if (duration < 60000) return `${(duration / 1000).toFixed(1)}s`;
  if (duration < 3600000) return `${(duration / 60000).toFixed(1)}min`;

  return `${(duration / 3600000).toFixed(1)}h`;
}

export function formatFileSize(bytes: number): string {
  if (bytes === 0) return '0 B';
  const k = 1024;
  const sizes = ['B', 'KB', 'MB', 'GB'];
  const i = Math.floor(Math.log(bytes) / Math.log(k));
  return parseFloat((bytes / Math.pow(k, i)).toFixed(2)) + ' ' + sizes[i];
}

export function getStatusColor(status: string): string {
  if (!status) {
    return 'bg-gray-100 text-gray-800 dark:bg-gray-900 dark:text-gray-200';
  }
  switch (status.toLowerCase()) {
    case 'pending':
      return 'bg-yellow-100 text-yellow-800 dark:bg-yellow-900 dark:text-yellow-200';
    case 'running':
      return 'bg-blue-100 text-blue-800 dark:bg-blue-900 dark:text-blue-200';
    case 'waiting':
      return 'bg-amber-100 text-amber-800 dark:bg-amber-900 dark:text-amber-200';
    case 'completed':
      return 'bg-green-100 text-green-800 dark:bg-green-900 dark:text-green-200';
    case 'failed':
      return 'bg-red-100 text-red-800 dark:bg-red-900 dark:text-red-200';
    case 'stopped':
      return 'bg-gray-100 text-gray-800 dark:bg-gray-900 dark:text-gray-200';
    default:
      return 'bg-gray-100 text-gray-800 dark:bg-gray-900 dark:text-gray-200';
  }
}

export function getTaskTypeColor(taskType: string): string {
  if (!taskType) {
    return 'bg-gray-100 text-gray-800 dark:bg-gray-900 dark:text-gray-200';
  }
  switch (taskType.toLowerCase()) {
    case 'upload':
    case 'asset_upload':
    case 'upload_process':
    case 'asset_upload_process':
      return 'bg-purple-100 text-purple-800 dark:bg-purple-900 dark:text-purple-200';
    case 'archive_asset_consume':
      return 'bg-violet-100 text-violet-800 dark:bg-violet-900 dark:text-violet-200';
    case 'tag_asset_consume':
    case 'avatar_asset_consume':
    case 'plugin_asset_consume':
      return 'bg-rose-100 text-rose-800 dark:bg-rose-900 dark:text-rose-200';
    case 'scan_all_categories':
      return 'bg-blue-100 text-blue-800 dark:bg-blue-900 dark:text-blue-200';
    case 'scan_single_category':
      return 'bg-indigo-100 text-indigo-800 dark:bg-indigo-900 dark:text-indigo-200';
    case 'scan_archive':
      return 'bg-cyan-100 text-cyan-800 dark:bg-cyan-900 dark:text-cyan-200';
    case 'generate_thumbnail':
      return 'bg-purple-100 text-purple-800 dark:bg-purple-900 dark:text-purple-200';
    case 'generate_category_cover':
      return 'bg-fuchsia-100 text-fuchsia-800 dark:bg-fuchsia-900 dark:text-fuchsia-200';
    case 'check_database':
      return 'bg-orange-100 text-orange-800 dark:bg-orange-900 dark:text-orange-200';
    case 'scan_plugins':
      return 'bg-pink-100 text-pink-800 dark:bg-pink-900 dark:text-pink-200';
    default:
      return 'bg-gray-100 text-gray-800 dark:bg-gray-900 dark:text-gray-200';
  }
}

export function getTaskTypeLabel(taskType: string): string {
  if (!taskType) {
    return '未知任务';
  }
  switch (taskType.toLowerCase()) {
    case 'upload':
    case 'asset_upload':
    case 'upload_process':
    case 'asset_upload_process':
      return '资源上传';
    case 'archive_asset_consume':
      return '档案资产消费';
    case 'tag_asset_consume':
      return '标签资产消费';
    case 'avatar_asset_consume':
      return '头像资产消费';
    case 'plugin_asset_consume':
      return '插件资产消费';
    case 'scan_all_categories':
      return '扫描所有分类';
    case 'scan_single_category':
      return '扫描分类';
    case 'scan_archive':
      return '档案扫描';
    case 'generate_thumbnail':
      return '生成缩略图';
    case 'generate_category_cover':
      return '生成分类封面';
    case 'check_database':
      return '数据库检查';
    case 'scan_plugins':
      return '插件扫描';
    default:
      return taskType;
  }
}

export function getStatusLabel(status: string, t?: (key: string) => string): string {
  if (!status) {
    return t ? t('settings.taskManagement.unknown') : '未知';
  }

  if (t) {
    switch (status.toLowerCase()) {
      case 'pending':
        return t('settings.taskManagement.pending');
      case 'running':
        return t('settings.taskManagement.running');
      case 'waiting':
        return '等待中';
      case 'completed':
        return t('settings.taskManagement.completed');
      case 'failed':
        return t('settings.taskManagement.failed');
      case 'stopped':
        return t('settings.taskManagement.stopped');
      default:
        return status;
    }
  } else {
    switch (status.toLowerCase()) {
      case 'pending':
        return '待执行';
      case 'running':
        return '执行中';
      case 'waiting':
        return '等待中';
      case 'completed':
        return '已完成';
      case 'failed':
        return '失败';
      case 'stopped':
        return '已停止';
      default:
        return status;
    }
  }
}

export function getPriorityLabel(priority: number): string {
  if (priority <= 10) return '最高';
  if (priority <= 20) return '高';
  if (priority <= 30) return '中';
  if (priority <= 40) return '低';
  return '最低';
}

export function getPriorityColor(priority: number): string {
  if (priority <= 10) return 'bg-red-100 text-red-800 dark:bg-red-900 dark:text-red-200';
  if (priority <= 20) return 'bg-orange-100 text-orange-800 dark:bg-orange-900 dark:text-orange-200';
  if (priority <= 30) return 'bg-yellow-100 text-yellow-800 dark:bg-yellow-900 dark:text-yellow-200';
  if (priority <= 40) return 'bg-blue-100 text-blue-800 dark:bg-blue-900 dark:text-blue-200';
  return 'bg-gray-100 text-gray-800 dark:bg-gray-900 dark:text-gray-200';
}

export function getTriggerSourceLabel(source: string): string {
  if (!source) return '未知';
  switch (source.toLowerCase()) {
    case 'manual':
      return '手动';
    case 'upload':
    case 'asset_upload':
      return '上传';
    case 'upload_process':
    case 'asset_upload_process':
      return '上传处理';
    case 'archive_asset_consume':
      return '档案资产消费';
    case 'tag_asset_consume':
      return '标签资产消费';
    case 'avatar_asset_consume':
      return '头像资产消费';
    case 'scan_all_categories':
      return '扫描所有分类';
    case 'scan_single_category':
      return '扫描分类';
    case 'scan_archive':
      return '扫描档案';
    case 'check_database':
      return '数据库检查';
    case 'generate_thumbnail':
      return '生成缩略图';
    default:
      return source;
  }
}
