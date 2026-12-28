import { For, Show, createSignal } from 'solid-js';
import { useLocation } from '@solidjs/router';
import { CheckCircle } from '@lucide/solid';
import { useLanguage } from '@/contexts/LanguageContext';
import { useAssistant } from '@/contexts/AssistantContext';
import type { AssistantChoice } from '@/lib/services/assistant-service';
import { cn } from '@/lib/utils/utils';

export function AssistantChoiceCard(props: { choices: AssistantChoice[] }) {
  const assistant = useAssistant();
  const { t } = useLanguage();
  const location = useLocation();
  const [selected, setSelected] = createSignal<Record<string, string>>({});

  const select = (choiceId: string, label: string) => {
    if (assistant.sending || selected()[choiceId]) return;
    setSelected((prev) => ({ ...prev, [choiceId]: label }));
    const path = location.pathname ?? '/';
    const pageContext = path === '/' ? '' : '当前页面路径: ' + path;
    void assistant.sendMessage(label, pageContext);
  };

  return (
    <For each={props.choices}>
      {(choice) => (
        <div class="rounded-xl border border-primary/25 bg-primary/5 p-3">
          <div class="text-sm font-medium text-foreground">{choice.title}</div>
          <div class="mt-2 grid gap-1.5">
            <For each={choice.options}>
              {(option) => {
                const isSelected = () => selected()[choice.id] === option.label;
                const isLocked = () => assistant.sending || Boolean(selected()[choice.id]);
                return (
                  <button
                    type="button"
                    disabled={isLocked()}
                    onClick={() => select(choice.id, option.label)}
                    class={cn(
                      'flex w-full flex-col items-start gap-0.5 rounded-lg border px-2.5 py-2 text-left text-xs transition-colors',
                      isSelected()
                        ? 'border-primary/50 bg-primary/10 text-foreground'
                        : 'border-border/70 bg-background/80 text-foreground/90 hover:border-primary/40 hover:bg-primary/5',
                      isLocked() && !isSelected() && 'cursor-not-allowed opacity-50'
                    )}
                  >
                    <span class="flex items-center gap-1.5 font-medium">
                      <Show when={isSelected()}>
                        <CheckCircle class="h-3.5 w-3.5 shrink-0 text-primary" />
                      </Show>
                      <span>{option.label}</span>
                    </span>
                    <Show when={option.description}>
                      <span class="text-[11px] leading-snug text-muted-foreground">
                        {option.description}
                      </span>
                    </Show>
                  </button>
                );
              }}
            </For>
          </div>
          <Show when={selected()[choice.id]}>
            <div class="mt-2 text-[11px] text-muted-foreground">
              {t('assistant.choiceSelected', { label: selected()[choice.id] })}
            </div>
          </Show>
        </div>
      )}
    </For>
  );
}
