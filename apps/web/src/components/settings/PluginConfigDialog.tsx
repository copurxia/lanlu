import { createSignal, createTrackedEffect, For, Show } from 'solid-js';
import { Plugin } from '@/lib/services/plugin-service';
import { PluginParameter, PluginSchemaService } from '@/lib/services/plugin-schema-service';
import { Dialog, DialogBody, DialogContent, DialogFooter } from '@/components/ui/dialog';
import { Button } from '@/components/ui/button';
import { Input } from '@/components/ui/input';
import { Textarea } from '@/components/ui/textarea';
import { Badge } from '@/components/ui/badge';
import { Alert, AlertDescription } from '@/components/ui/alert';
import { Switch } from '@/components/ui/switch';
import { TagInput } from '@/components/ui/tag-input';
import { useLanguage } from '@/contexts/LanguageContext';
import { AlertCircle } from '@lucide/solid';

interface PluginConfigDialogProps {
  open: boolean;
  onOpenChange: (open: boolean) => void;
  plugin: Plugin | null;
  onConfigSaved?: () => void;
}

type PluginFormValue = string | number | boolean | string[] | null | undefined;

function isPluginParameter(value: unknown): value is PluginParameter {
  return (
    typeof value === 'object' &&
    value !== null &&
    'type' in value &&
    'desc' in value
  );
}

function hasConfiguredValue(value: unknown): boolean {
  if (value === undefined || value === null) return false;
  return typeof value !== 'string' || value !== '';
}

function parseBooleanValue(value: unknown): boolean {
  if (typeof value === 'boolean') return value;
  if (typeof value === 'number') return value !== 0;
  if (typeof value === 'string') {
    const normalized = value.trim().toLowerCase();
    if (['true', '1', 'yes', 'on'].includes(normalized)) return true;
    if (['false', '0', 'no', 'off', ''].includes(normalized)) return false;
  }
  return Boolean(value);
}

function normalizeArrayItems(items: string[]): string[] {
  const normalized = items.map(item => String(item ?? '').trim());
  const seen = new Set<string>();
  const result: string[] = [];

  normalized.forEach(item => {
    if (item === '') return;
    if (seen.has(item)) return;
    seen.add(item);
    result.push(item);
  });

  if (normalized.some(item => item === '')) {
    result.push('');
  }

  return result;
}

function parseArrayItems(value: unknown): string[] {
  if (Array.isArray(value)) {
    return normalizeArrayItems(value.map(item => String(item ?? '')));
  }

  const text = String(value ?? '').trim();
  if (!text) return [];

  try {
    const parsed = JSON.parse(text);
    if (!Array.isArray(parsed)) {
      throw new Error('Array parameters must use a JSON array.');
    }
    return normalizeArrayItems(parsed.map(item => String(item ?? '')));
  } catch (error) {
    if (text.startsWith('[')) {
      throw error instanceof Error ? error : new Error('Array parameters must use a JSON array.');
    }
  }

  return normalizeArrayItems(
    text
      .split(/[\n,]/)
      .map(item => item.trim())
      .filter(item => item.length > 0)
  );
}

function toTextFieldValue(value: unknown): string {
  if (typeof value === 'string') return value;
  if (typeof value === 'number') return String(value);
  return '';
}

function toIntegerFieldValue(value: unknown): string | number {
  if (typeof value === 'number' || typeof value === 'string') {
    return value;
  }
  return '';
}

function getInitialFieldValue(param: PluginParameter): PluginFormValue {
  const rawValue = hasConfiguredValue(param.value) ? param.value : param.default_value;

  switch (param.type) {
    case 'bool':
      return parseBooleanValue(rawValue);
    case 'array':
      return parseArrayItems(rawValue);
    case 'int':
      return toIntegerFieldValue(rawValue);
    case 'string':
    default:
      return toTextFieldValue(rawValue);
  }
}

function getPersistedFieldValue(param: PluginParameter, value: PluginFormValue): unknown {
  switch (param.type) {
    case 'bool':
      return parseBooleanValue(value);
    case 'array':
      return parseArrayItems(value);
    case 'int':
      return value !== undefined ? toIntegerFieldValue(value) : toIntegerFieldValue(param.default_value);
    case 'string':
    default:
      return value !== undefined ? toTextFieldValue(value) : toTextFieldValue(param.default_value);
  }
}

export function PluginConfigDialog(props: PluginConfigDialogProps) {
  const { t } = useLanguage();
  const [saving, setSaving] = createSignal(false);
  const [parameters, setParameters] = createSignal<PluginParameter[]>([]);
  const [formValues, setFormValues] = createSignal<Record<string, PluginFormValue>>({});
  const [loadingSchema, setLoadingSchema] = createSignal(false);
  const [schemaError, setSchemaError] = createSignal('');

  createTrackedEffect(() => {
    const plugin = props.plugin;
    if (!plugin) return;

    let cancelled = false;

    const loadPluginSchema = async () => {
      setLoadingSchema(true);
      setSchemaError('');

      try {
        const schemaResponse = await PluginSchemaService.getPluginSchema(plugin.namespace);
        if (cancelled) return;

        if (schemaResponse.has_schema && schemaResponse.parameters) {
          let pluginParameters: PluginParameter[] = [];
          if (typeof schemaResponse.parameters === 'string') {
            try {
              const parsed = JSON.parse(schemaResponse.parameters) as unknown;
              pluginParameters = Array.isArray(parsed) ? parsed.filter(isPluginParameter) : [];
            } catch (e) {
              console.error('Failed to parse parameters JSON:', e);
            }
          } else {
            pluginParameters = schemaResponse.parameters;
          }

          setParameters(pluginParameters);

          const initialValues: Record<string, PluginFormValue> = {};
          pluginParameters.forEach((param: PluginParameter, index: number) => {
            initialValues['param' + index] = getInitialFieldValue(param);
          });

          setFormValues(initialValues);
          setSchemaError('');
        } else {
          setParameters([]);
          setSchemaError(schemaResponse.message || '插件不支持参数配置');
        }
      } catch (error) {
        console.error('Failed to load plugin schema:', error);
        if (!cancelled) setSchemaError('加载插件参数失败');
      } finally {
        if (!cancelled) setLoadingSchema(false);
      }
    };

    void loadPluginSchema();

    return () => {
      cancelled = true;
    };
  });

  const handleSave = async () => {
    const plugin = props.plugin;
    if (!plugin) return;

    try {
      setSaving(true);
      setSchemaError('');

      const values = formValues();
      const updatedParameters = parameters().map((param, index) => {
        const paramName = 'param' + index;
        const value = values[paramName];

        return {
          name: param.name,
          type: param.type,
          desc: param.desc,
          default_value: param.default_value,
          value: getPersistedFieldValue(param, value)
        };
      });

      await PluginSchemaService.updatePluginConfigWithValidation(plugin.namespace, { parameters: updatedParameters });

      props.onOpenChange(false);
      props.onConfigSaved?.();
    } catch (error) {
      console.error('Failed to save config:', error);
      setSchemaError(error instanceof Error ? error.message : '保存插件参数失败');
    } finally {
      setSaving(false);
    }
  };

  const handleCancel = () => {
    props.onOpenChange(false);
  };

  const handleFieldChange = (paramName: string, value: PluginFormValue) => {
    setFormValues(prev => ({
      ...prev,
      [paramName]: value
    }));
  };

  const getValue = (paramName: string): PluginFormValue => formValues()[paramName];

  const renderParameterField = (param: PluginParameter, paramName: string) => {
    switch (param.type) {
      case 'string':
        if (param.desc.includes('description') || param.desc.includes('comment')) {
          return (
            <Textarea
              value={toTextFieldValue(getValue(paramName))}
              onChange={(e: any) => handleFieldChange(paramName, e.target.value)}
              rows={2}
              class="resize-none"
              placeholder={toTextFieldValue(param.default_value)}
            />
          );
        }
        return (
          <Input
            type="text"
            value={toTextFieldValue(getValue(paramName))}
            onChange={(e: any) => handleFieldChange(paramName, e.target.value)}
            placeholder={toTextFieldValue(param.default_value)}
          />
        );

      case 'int':
        return (
          <Input
            type="number"
            value={toIntegerFieldValue(getValue(paramName))}
            onChange={(e: any) => handleFieldChange(paramName, e.target.value)}
            placeholder={toTextFieldValue(param.default_value)}
          />
        );

      case 'bool':
        return (
          <div class="flex items-center gap-2">
            <Switch
              checked={parseBooleanValue(getValue(paramName))}
              onCheckedChange={(checked: boolean) => handleFieldChange(paramName, checked)}
            />
            <span class="text-sm text-muted-foreground">
              {parseBooleanValue(getValue(paramName)) ? t('settings.enabled') : t('settings.disabled')}
            </span>
          </div>
        );

      case 'array': {
        const arrayValue = () => parseArrayItems(getValue(paramName));
        return (
          <div class="space-y-2">
            <TagInput
              value={arrayValue()}
              onChange={(nextTags: string[]) => handleFieldChange(paramName, nextTags)}
              placeholder="输入后按回车添加；直接回车添加空项"
              enableAutocomplete={false}
              allowEmpty={true}
              disabled={saving()}
            />
            <span class="text-xs text-muted-foreground">
              按回车添加项目，输入内容后回车添加普通项，直接回车添加空项。点击标签上的 × 删除。
            </span>
          </div>
        );
      }

      default:
        return (
          <Input
            type="text"
            value={toTextFieldValue(getValue(paramName))}
            onChange={(e: any) => handleFieldChange(paramName, e.target.value)}
            placeholder={toTextFieldValue(param.default_value)}
          />
        );
    }
  };

  return (
    <Show when={props.plugin}>
      <Dialog open={props.open} onOpenChange={props.onOpenChange}>
        <DialogContent size="xl">
          <DialogBody class="space-y-4">
            <Show when={schemaError()}>
              <Alert variant="destructive">
                <AlertCircle class="h-4 w-4" />
                <AlertDescription>{schemaError()}</AlertDescription>
              </Alert>
            </Show>

            <Show
              when={!loadingSchema()}
              fallback={
                <div class="flex items-center justify-center py-16">
                  <div class="animate-spin rounded-full h-8 w-8 border-b-2 border-primary"></div>
                </div>
              }
            >
              <Show
                when={parameters().length > 0}
                fallback={
                  <div class="text-center py-8 text-muted-foreground">
                    {t('settings.noConfigurationRequired')}
                  </div>
                }
              >
                <div class="space-y-4">
                  <For each={parameters()}>
                    {(param, index) => {
                      const paramName = () => 'param' + index();
                      return (
                        <div class="space-y-2">
                          <div class="flex items-center gap-2">
                            <label class="text-sm font-medium">{param.desc}</label>
                            <Badge variant="secondary" class="text-xs px-1 py-0">
                              {param.type}
                            </Badge>
                          </div>
                          <div>
                            {renderParameterField(param, paramName())}
                          </div>
                        </div>
                      );
                    }}
                  </For>
                </div>
              </Show>
            </Show>
          </DialogBody>

          <DialogFooter>
            <Button variant="outline" onClick={handleCancel} disabled={saving()}>
              {t('common.cancel')}
            </Button>
            <Button onClick={handleSave} disabled={saving() || parameters().length === 0}>
              {saving() ? t('common.saving') : t('common.save')}
            </Button>
          </DialogFooter>
        </DialogContent>
      </Dialog>
    </Show>
  );
}
