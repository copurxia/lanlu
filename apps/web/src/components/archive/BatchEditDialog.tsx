import { createMemo, createSignal, For, Show } from "solid-js";
import { Dialog, DialogBody, DialogContent, DialogFooter, DialogHeader, DialogTitle } from "@/components/ui/dialog";
import { Button } from "@/components/ui/button";
import { Checkbox } from "@/components/ui/checkbox";
import { Input } from "@/components/ui/input";
import { Textarea } from "@/components/ui/textarea";
import { Select, SelectContent, SelectItem, SelectTrigger, SelectValue } from "@/components/ui/select";
import { parseTags } from "@/lib/utils/tag-utils";

export type BatchEditScope = "all" | "archive" | "tankoubon";
export type SummaryMode = "append" | "replace" | "clear";

export interface BatchEditPayload {
  scope: BatchEditScope;
  updateTitle: boolean;
  titlePrefix: string;
  titleSuffix: string;
  updateSummary: boolean;
  summaryMode: SummaryMode;
  summaryValue: string;
  updateTags: boolean;
  tagsAdd: string[];
  tagsRemove: string[];
  runMetadataPlugin: boolean;
  metadataPluginNamespace: string;
  metadataPluginParam: string;
}

interface BatchEditDialogProps {
  open: boolean;
  onOpenChange: (open: boolean) => void;
  totalSelected: number;
  selectedArchiveCount: number;
  selectedTankoubonCount: number;
  metadataPluginOptions: Array<{ namespace: string; name: string }>;
  applying?: boolean;
  t: (key: string) => string;
  onApply: (payload: BatchEditPayload) => Promise<boolean>;
}

export function BatchEditDialog(props: BatchEditDialogProps) {
  const [scope, setScope] = createSignal<BatchEditScope>("all");
  const [updateTitle, setUpdateTitle] = createSignal(false);
  const [titlePrefix, setTitlePrefix] = createSignal("");
  const [titleSuffix, setTitleSuffix] = createSignal("");
  const [updateSummary, setUpdateSummary] = createSignal(false);
  const [summaryMode, setSummaryMode] = createSignal<SummaryMode>("append");
  const [summaryValue, setSummaryValue] = createSignal("");
  const [updateTags, setUpdateTags] = createSignal(false);
  const [tagsAddRaw, setTagsAddRaw] = createSignal("");
  const [tagsRemoveRaw, setTagsRemoveRaw] = createSignal("");
  const [runMetadataPlugin, setRunMetadataPlugin] = createSignal(false);
  const [metadataPluginNamespace, setMetadataPluginNamespace] = createSignal("");
  const [metadataPluginParam, setMetadataPluginParam] = createSignal("");

  const effectiveArchiveCount = () => (scope() === "tankoubon" ? 0 : props.selectedArchiveCount);
  const effectiveTankCount = () => (scope() === "archive" ? 0 : props.selectedTankoubonCount);
  const effectiveTotalCount = () => effectiveArchiveCount() + effectiveTankCount();
  const hasAnyFieldEnabled = () => updateTitle() || updateSummary() || updateTags() || runMetadataPlugin();
  const pluginReady = () => !runMetadataPlugin() || metadataPluginNamespace().trim().length > 0;

  const tagsAdd = createMemo(() => parseTags(tagsAddRaw()));
  const tagsRemove = createMemo(() => parseTags(tagsRemoveRaw()));

  const summaryLines = createMemo(() => {
    const t = props.t;
    const lines: string[] = [];
    if (updateTitle() && (titlePrefix().trim() || titleSuffix().trim())) {
      lines.push(
        `${t("home.batchEditTitleField")}: +${titlePrefix().trim() || "''"} / +${titleSuffix().trim() || "''"}`
      );
    }
    if (updateSummary()) {
      const modeLabel =
        summaryMode() === "append"
          ? t("home.batchSummaryAppend")
          : summaryMode() === "replace"
            ? t("home.batchSummaryReplace")
            : t("home.batchSummaryClear");
      lines.push(`${t("archive.summary")}: ${modeLabel}`);
    }
    if (updateTags()) {
      lines.push(`${t("archive.tags")}: +${tagsAdd().length} / -${tagsRemove().length}`);
    }
    if (runMetadataPlugin()) {
      lines.push(
        `${t("home.batchMetadataPluginField")}: ${metadataPluginNamespace() || t("home.batchMetadataPluginNotSelected")}`
      );
    }
    return lines;
  });

  const handleApply = async () => {
    const applied = await props.onApply({
      scope: scope(),
      updateTitle: updateTitle(),
      titlePrefix: titlePrefix(),
      titleSuffix: titleSuffix(),
      updateSummary: updateSummary(),
      summaryMode: summaryMode(),
      summaryValue: summaryValue(),
      updateTags: updateTags(),
      tagsAdd: tagsAdd(),
      tagsRemove: tagsRemove(),
      runMetadataPlugin: runMetadataPlugin(),
      metadataPluginNamespace: metadataPluginNamespace(),
      metadataPluginParam: metadataPluginParam(),
    });
    if (applied) props.onOpenChange(false);
  };

  return (
    <Dialog open={props.open} onOpenChange={props.onOpenChange}>
      <DialogContent size="lg">
        <DialogHeader>
          <DialogTitle>{props.t("home.batchEditTitle")}</DialogTitle>
        </DialogHeader>
        <DialogBody class="space-y-5">
          <div class="rounded-md border p-3 text-sm space-y-1">
            <div class="font-medium">
              {props.t("common.selected")}: {props.totalSelected}
            </div>
            <div class="text-muted-foreground text-xs">
              Archive: {props.selectedArchiveCount} / Tankoubon: {props.selectedTankoubonCount}
            </div>
          </div>

          <div class="space-y-2">
            <label class="text-sm font-medium">{props.t("home.batchScopeLabel")}</label>
            <Select value={scope()} onValueChange={(value: any) => setScope(value as BatchEditScope)}>
              <SelectTrigger>
                <SelectValue />
              </SelectTrigger>
              <SelectContent>
                <SelectItem value="all">{props.t("home.batchScopeAll")}</SelectItem>
                <SelectItem value="archive">{props.t("home.batchScopeArchive")}</SelectItem>
                <SelectItem value="tankoubon">{props.t("home.batchScopeTankoubon")}</SelectItem>
              </SelectContent>
            </Select>
          </div>

          <div class="space-y-3 rounded-md border p-3">
            <label class="flex items-center gap-2 text-sm font-medium">
              <Checkbox checked={updateTitle()} onCheckedChange={(checked: any) => setUpdateTitle(Boolean(checked))} />
              {props.t("home.batchEditTitleField")}
            </label>
            <Show when={updateTitle()}>
              <div class="grid gap-2 sm:grid-cols-2">
                <Input
                  value={titlePrefix()}
                  onChange={(e: any) => setTitlePrefix(e.target.value)}
                  placeholder={props.t("home.batchTitlePrefixPlaceholder")}
                />
                <Input
                  value={titleSuffix()}
                  onChange={(e: any) => setTitleSuffix(e.target.value)}
                  placeholder={props.t("home.batchTitleSuffixPlaceholder")}
                />
              </div>
            </Show>
          </div>

          <div class="space-y-3 rounded-md border p-3">
            <label class="flex items-center gap-2 text-sm font-medium">
              <Checkbox checked={updateSummary()} onCheckedChange={(checked: any) => setUpdateSummary(Boolean(checked))} />
              {props.t("archive.summary")}
            </label>
            <Show when={updateSummary()}>
              <div class="space-y-2">
                <Select value={summaryMode()} onValueChange={(value: any) => setSummaryMode(value as SummaryMode)}>
                  <SelectTrigger>
                    <SelectValue />
                  </SelectTrigger>
                  <SelectContent>
                    <SelectItem value="append">{props.t("home.batchSummaryAppend")}</SelectItem>
                    <SelectItem value="replace">{props.t("home.batchSummaryReplace")}</SelectItem>
                    <SelectItem value="clear">{props.t("home.batchSummaryClear")}</SelectItem>
                  </SelectContent>
                </Select>
                <Show when={summaryMode() !== "clear"}>
                  <Textarea
                    value={summaryValue()}
                    onChange={(e: any) => setSummaryValue(e.target.value)}
                    placeholder={props.t("home.batchSummaryPlaceholder")}
                    rows={3}
                  />
                </Show>
              </div>
            </Show>
          </div>

          <div class="space-y-3 rounded-md border p-3">
            <label class="flex items-center gap-2 text-sm font-medium">
              <Checkbox checked={updateTags()} onCheckedChange={(checked: any) => setUpdateTags(Boolean(checked))} />
              {props.t("archive.tags")}
            </label>
            <Show when={updateTags()}>
              <div class="grid gap-2 sm:grid-cols-2">
                <Input
                  value={tagsAddRaw()}
                  onChange={(e: any) => setTagsAddRaw(e.target.value)}
                  placeholder={props.t("home.batchTagsAddPlaceholder")}
                />
                <Input
                  value={tagsRemoveRaw()}
                  onChange={(e: any) => setTagsRemoveRaw(e.target.value)}
                  placeholder={props.t("home.batchTagsRemovePlaceholder")}
                />
              </div>
            </Show>
          </div>

          <div class="space-y-3 rounded-md border p-3">
            <label class="flex items-center gap-2 text-sm font-medium">
              <Checkbox checked={runMetadataPlugin()} onCheckedChange={(checked: any) => setRunMetadataPlugin(Boolean(checked))} />
              {props.t("home.batchMetadataPluginField")}
            </label>
            <Show when={runMetadataPlugin()}>
              <div class="space-y-2">
                <Select value={metadataPluginNamespace()} onValueChange={setMetadataPluginNamespace}>
                  <SelectTrigger>
                    <SelectValue placeholder={props.t("archive.metadataPluginSelectPlaceholder")} />
                  </SelectTrigger>
                  <SelectContent>
                    <Show
                      when={props.metadataPluginOptions.length > 0}
                      fallback={
                        <div class="px-2 py-1.5 text-sm text-muted-foreground">
                          {props.t("archive.metadataPluginNoPlugins")}
                        </div>
                      }
                    >
                      <For each={props.metadataPluginOptions}>
                        {(plugin) => (
                          <SelectItem value={plugin.namespace}>
                            {plugin.name} ({plugin.namespace})
                          </SelectItem>
                        )}
                      </For>
                    </Show>
                  </SelectContent>
                </Select>
                <Input
                  value={metadataPluginParam()}
                  onChange={(e: any) => setMetadataPluginParam(e.target.value)}
                  placeholder={props.t("archive.metadataPluginParamPlaceholder")}
                />
              </div>
            </Show>
          </div>

          <div class="rounded-md border p-3 text-xs text-muted-foreground space-y-1">
            <div class="font-medium text-foreground">
              {props.t("home.batchPreviewTarget").replace("{count}", String(effectiveTotalCount()))}
            </div>
            <Show
              when={summaryLines().length > 0}
              fallback={<div>{props.t("home.batchEditNoFieldSelected")}</div>}
            >
              <For each={summaryLines()}>{(line) => <div>• {line}</div>}</For>
            </Show>
          </div>
        </DialogBody>
        <DialogFooter>
          <Button variant="outline" onClick={() => props.onOpenChange(false)} disabled={props.applying ?? false}>
            {props.t("common.cancel")}
          </Button>
          <Button
            onClick={() => void handleApply()}
            disabled={!hasAnyFieldEnabled() || !pluginReady() || (props.applying ?? false) || effectiveTotalCount() <= 0}
          >
            {(props.applying ?? false)
              ? props.t("common.loading")
              : props.t("home.batchApplyToCount").replace("{count}", String(effectiveTotalCount()))}
          </Button>
        </DialogFooter>
      </DialogContent>
    </Dialog>
  );
}
