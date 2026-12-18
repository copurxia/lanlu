import { describe, expect, it } from 'vitest';
import {
  formatFileSize,
  formatTaskDuration,
  getPriorityColor,
  getPriorityLabel,
  getStatusColor,
  getStatusLabel,
  getTaskTypeColor,
  getTaskTypeLabel,
  getTriggerSourceLabel,
  isTerminalStatus,
  normalizeTask,
  parseTaskListStreamPayload,
  parseTaskParameters,
  parseTaskStreamPayload,
} from './taskpool-service-utils';

describe('normalizeTask', () => {
  it('maps snake_case backend records and fills defaults', () => {
    const task = normalizeTask({
      id: '12',
      name: 'Job',
      status: 'completed',
      progress: '50',
      waiting_reason: 'quota',
      active_key: 'aw',
      task_type: 'scan_archive',
      plugin_namespace: 'ns',
      parameters: '{"a":1}',
      priority: '20',
      created_at: '2024-01-01',
      trigger_source: 'manual',
      extra: 'ignored',
    });
    expect(task).toEqual({
      id: 12,
      name: 'Job',
      status: 'completed',
      progress: 50,
      message: '',
      phase: undefined,
      waitingReason: 'quota',
      activeKey: 'aw',
      taskType: 'scan_archive',
      pluginNamespace: 'ns',
      parameters: { a: 1 },
      result: '',
      createdAt: '2024-01-01',
      startedAt: '',
      completedAt: '',
      priority: 20,
      groupId: '',
      timeoutAt: '',
      triggerSource: 'manual',
    });
  });

  it('handles invalid payloads with safe defaults', () => {
    const task = normalizeTask(null);
    expect(task.id).toBe(0);
    expect(task.status).toBe('pending');
    expect(task.priority).toBe(50);
    expect(normalizeTask({ status: 'weird' }).status).toBe('pending');
  });
});

describe('parseTaskParameters', () => {
  it('parses object and JSON string inputs', () => {
    expect(parseTaskParameters('{"x":1}')).toEqual({ x: 1 });
    expect(parseTaskParameters('  ')).toEqual({});
    expect(parseTaskParameters({ y: 2 })).toEqual({ y: 2 });
    expect(parseTaskParameters('[1,2]')).toEqual({});
    expect(parseTaskParameters(42)).toEqual({});
  });
});

describe('parseTaskStreamPayload', () => {
  it('parses nested and flat stream events', () => {
    const nested = parseTaskStreamPayload(
      JSON.stringify({
        task: { id: 1, status: 'running', task_type: 'upload' },
        stream: { log_delta: 'delta', log_tail: 'tail', log_bytes: 12, mode: 'delta' },
        event_type: 'task',
        v: 3,
      })
    );
    expect(nested?.task.id).toBe(1);
    expect(nested?.logDelta).toBe('delta');
    expect(nested?.logTail).toBe('tail');
    expect(nested?.logBytes).toBe(12);
    expect(nested?.mode).toBe('delta');
    expect(nested?.eventType).toBe('task');
    expect(nested?.version).toBe(3);

    const flat = parseTaskStreamPayload(
      JSON.stringify({ id: 2, status: 'failed', log: 'boom' })
    );
    expect(flat?.task.status).toBe('failed');
    expect(flat?.log).toBe('boom');

    expect(parseTaskStreamPayload('')).toBeNull();
    expect(parseTaskStreamPayload('[]')).toBeNull();
    expect(parseTaskStreamPayload('{')).toBeNull();
  });
});

describe('parseTaskListStreamPayload', () => {
  it('parses wrapped and bare page payloads', () => {
    const wrapped = parseTaskListStreamPayload(
      JSON.stringify({
        data: {
          tasks: [{ id: 1, status: 'pending' }, { id: 2, status: 'running' }],
          total: 4,
          totalAll: 9,
          page: '2',
          pageSize: '20',
          totalPages: 3,
        },
        event_type: 'tasks',
        v: 5,
      })
    );
    expect(wrapped?.page.tasks.map((task) => task.id)).toEqual([1, 2]);
    expect(wrapped?.page.total).toBe(4);
    expect(wrapped?.page.totalAll).toBe(9);
    expect(wrapped?.page.page).toBe(2);
    expect(wrapped?.page.pageSize).toBe(20);
    expect(wrapped?.page.totalPages).toBe(3);
    expect(wrapped?.eventType).toBe('tasks');
    expect(wrapped?.version).toBe(5);

    const bare = parseTaskListStreamPayload(JSON.stringify({ tasks: [{ id: 3 }] }));
    expect(bare?.page.tasks[0].id).toBe(3);
    expect(bare?.page.page).toBe(1);
    expect(bare?.page.pageSize).toBe(10);
    expect(parseTaskListStreamPayload(null)).toBeNull();
  });
});

describe('formatters and labels', () => {
  it('detects terminal statuses', () => {
    expect(isTerminalStatus('completed')).toBe(true);
    expect(isTerminalStatus('failed')).toBe(true);
    expect(isTerminalStatus('stopped')).toBe(true);
    expect(isTerminalStatus('running')).toBe(false);
  });

  it('formats durations', () => {
    expect(formatTaskDuration('', '')).toBe('-');
    expect(formatTaskDuration('2024-01-01T00:00:00Z', '2024-01-01T00:00:00.500Z')).toBe('500ms');
    expect(formatTaskDuration('2024-01-01T00:00:00Z', '2024-01-01T00:00:02Z')).toBe('2.0s');
    expect(formatTaskDuration('2024-01-01T00:00:00Z', '2024-01-01T00:02:00Z')).toBe('2.0min');
    expect(formatTaskDuration('2024-01-01T00:00:00Z', '2024-01-01T02:00:00Z')).toBe('2.0h');
  });

  it('formats file sizes and priority labels', () => {
    expect(formatFileSize(0)).toBe('0 B');
    expect(formatFileSize(1024)).toBe('1 KB');
    expect(formatFileSize(1024 * 1024 * 1.5)).toBe('1.5 MB');
    expect(getPriorityLabel(10)).toBe('最高');
    expect(getPriorityLabel(25)).toBe('中');
    expect(getPriorityLabel(99)).toBe('最低');
    expect(getPriorityColor(10)).toContain('red');
    expect(getPriorityColor(99)).toContain('gray');
  });

  it('maps status, task type and trigger source labels', () => {
    expect(getStatusColor('')).toContain('gray');
    expect(getStatusColor('running')).toContain('blue');
    expect(getStatusColor('unknown')).toContain('gray');
    expect(getTaskTypeColor('scan_archive')).toContain('cyan');
    expect(getTaskTypeColor('unknown')).toContain('gray');
    expect(getTaskTypeLabel('')).toBe('未知任务');
    expect(getTaskTypeLabel('scan_all_categories')).toBe('扫描所有分类');
    expect(getTaskTypeLabel('custom')).toBe('custom');
    expect(getStatusLabel('running')).toBe('执行中');
    expect(getStatusLabel('')).toBe('未知');
    expect(getStatusLabel('running', (key) => `t:${key}`)).toBe('t:settings.taskManagement.running');
    expect(getStatusLabel('waiting', (key) => `t:${key}`)).toBe('等待中');
    expect(getTriggerSourceLabel('')).toBe('未知');
    expect(getTriggerSourceLabel('manual')).toBe('手动');
    expect(getTriggerSourceLabel('asset_upload_process')).toBe('上传处理');
    expect(getTriggerSourceLabel('other')).toBe('other');
  });
});
