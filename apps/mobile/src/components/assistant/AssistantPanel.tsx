import React, {useEffect, useMemo, useRef, useState} from 'react';
import {
  Modal,
  ScrollView,
  StyleSheet,
  Text,
  TextInput,
  TouchableOpacity,
  View,
} from 'react-native';
import FastImage, {type Source as FastImageSource} from '@d11/react-native-fast-image';
import {useSafeAreaInsets} from 'react-native-safe-area-context';
import {
  CheckCircle,
  ChevronDown,
  LoaderCircle,
  SendHorizontal,
  Sparkles,
  Square,
  Trash2,
  X,
  XCircle,
} from 'lucide-react-native';

import {useAssistant, type AssistantMessage} from '../../assistant/AssistantContext';
import type {AssistantAttachment} from '../../api/assistant';
import {buildAuthorizedAssetImageSource} from '../../api/client';
import {useI18n} from '../../i18n';
import {spacing, radius} from '../../theme/colors';
import {useTheme} from '../../theme/ThemeContext';

type Props = {
  onOpenArchive?: (archiveId: string) => void;
  pageContext?: string;
};

function parseInline(text: string, keyPrefix: string, colors: {text: string; primary: string; surfaceMuted: string}) {
  const nodes: React.ReactNode[] = [];
  const pattern = /(\*\*[^*]+\*\*|`[^`]+`)/g;
  let lastIndex = 0;
  let match: RegExpExecArray | null;
  let index = 0;
  while ((match = pattern.exec(text)) !== null) {
    if (match.index > lastIndex) {
      nodes.push(text.slice(lastIndex, match.index));
    }
    const token = match[0];
    if (token.startsWith('**') && token.endsWith('**')) {
      nodes.push(
        <Text key={`${keyPrefix}-b-${index}`} style={{fontWeight: '800', color: colors.text}}>
          {token.slice(2, -2)}
        </Text>,
      );
    } else if (token.startsWith('`') && token.endsWith('`')) {
      nodes.push(
        <Text
          key={`${keyPrefix}-c-${index}`}
          style={{
            backgroundColor: colors.surfaceMuted,
            color: colors.primary,
            fontFamily: 'monospace',
            fontSize: 12,
          }}>
          {token.slice(1, -1)}
        </Text>,
      );
    }
    lastIndex = pattern.lastIndex;
    index += 1;
  }
  if (lastIndex < text.length) {
    nodes.push(text.slice(lastIndex));
  }
  return nodes;
}

function parseTableRow(row: string): string[] {
  let inner = row.trim();
  if (inner.startsWith('|')) inner = inner.slice(1);
  if (inner.endsWith('|')) inner = inner.slice(0, -1);
  return inner.split('|').map(cell => cell.trim());
}

function isTableSeparator(cells: string[]): boolean {
  return cells.length > 0 && cells.every(cell => /^:?-{1,}:?$/.test(cell));
}

function MarkdownText({content}: {content: string}) {
  const {colors} = useTheme();
  const lines = content.replace(/\r\n/g, '\n').split('\n');
  const blocks: React.ReactNode[] = [];
  let paragraph: string[] = [];
  let listType: 'bullet' | 'ordered' | null = null;
  let listItems: string[] = [];

  function flushParagraph() {
    if (paragraph.length === 0) return;
    const text = paragraph.join('\n');
    blocks.push(
      <Text key={`p-${blocks.length}`} style={{color: colors.text, fontSize: 14, lineHeight: 21}}>
        {parseInline(text, `p-${blocks.length}`, colors)}
      </Text>,
    );
    paragraph = [];
  }
  function flushList() {
    if (!listType || listItems.length === 0) {
      listType = null;
      listItems = [];
      return;
    }
    const currentType = listType;
    const items = listItems;
    blocks.push(
      <View key={`list-${blocks.length}`} style={{gap: 4}}>
        {items.map((item, idx) => (
          <View key={idx} style={{flexDirection: 'row', gap: 6}}>
            <Text style={{color: colors.textMuted, fontSize: 14, lineHeight: 21}}>
              {currentType === 'ordered' ? `${idx + 1}.` : '•'}
            </Text>
            <Text style={{color: colors.text, flex: 1, fontSize: 14, lineHeight: 21}}>
              {parseInline(item, `li-${blocks.length}-${idx}`, colors)}
            </Text>
          </View>
        ))}
      </View>,
    );
    listType = null;
    listItems = [];
  }

  for (let idx = 0; idx < lines.length; idx += 1) {
    const rawLine = lines[idx];
    const line = rawLine.trim();
    if (!line) {
      flushParagraph();
      flushList();
      continue;
    }
    if (line.startsWith('|') && line.includes('|')) {
      flushParagraph();
      flushList();
      const tableLines: string[] = [];
      while (idx < lines.length && lines[idx].trim().startsWith('|')) {
        tableLines.push(lines[idx].trim());
        idx += 1;
      }
      idx -= 1;
      const rows = tableLines
        .map(parseTableRow)
        .filter(cells => cells.length > 0 && !isTableSeparator(cells));
      if (rows.length > 0) {
        const header = rows[0];
        const body = rows.slice(1);
        blocks.push(
          <View
            key={`t-${blocks.length}`}
            style={{
              borderColor: colors.border,
              borderRadius: radius.sm,
              borderWidth: StyleSheet.hairlineWidth,
              overflow: 'hidden',
            }}>
            <View style={{backgroundColor: colors.surfaceMuted, flexDirection: 'row'}}>
              {header.map((cell, cellIdx) => (
                <Text
                  key={cellIdx}
                  style={{
                    color: colors.textMuted,
                    flex: 1,
                    fontSize: 11,
                    fontWeight: '700',
                    paddingHorizontal: 6,
                    paddingVertical: 4,
                  }}>
                  {parseInline(cell, `th-${blocks.length}-${cellIdx}`, colors)}
                </Text>
              ))}
            </View>
            {body.map((row, rowIdx) => (
              <View
                key={rowIdx}
                style={{
                  borderTopColor: colors.border,
                  borderTopWidth: StyleSheet.hairlineWidth,
                  flexDirection: 'row',
                }}>
                {row.map((cell, cellIdx) => (
                  <Text
                    key={cellIdx}
                    style={{
                      color: colors.text,
                      flex: 1,
                      fontSize: 11,
                      paddingHorizontal: 6,
                      paddingVertical: 4,
                    }}>
                    {parseInline(cell, `td-${blocks.length}-${rowIdx}-${cellIdx}`, colors)}
                  </Text>
                ))}
              </View>
            ))}
          </View>,
        );
      }
      continue;
    }
    const heading = /^(#{1,6})\s+(.*)$/.exec(line);
    if (heading) {
      flushParagraph();
      flushList();
      const level = heading[1].length;
      blocks.push(
        <Text
          key={`h-${blocks.length}`}
          style={{
            color: colors.text,
            fontSize: level === 1 ? 18 : level === 2 ? 16 : 15,
            fontWeight: '800',
          }}>
          {parseInline(heading[2], `h-${blocks.length}`, colors)}
        </Text>,
      );
      continue;
    }
    const bullet = /^[-*•]\s+(.*)$/.exec(line);
    if (bullet) {
      flushParagraph();
      if (listType !== 'bullet') {
        flushList();
        listType = 'bullet';
      }
      listItems.push(bullet[1]);
      continue;
    }
    const ordered = /^\d+[.)]\s+(.*)$/.exec(line);
    if (ordered) {
      flushParagraph();
      if (listType !== 'ordered') {
        flushList();
        listType = 'ordered';
      }
      listItems.push(ordered[1]);
      continue;
    }
    flushList();
    paragraph.push(line);
  }
  flushParagraph();
  flushList();

  return <View style={{gap: 6}}>{blocks}</View>;
}

function AttachmentCard({
  attachment,
  onOpenArchive,
}: {
  attachment: AssistantAttachment;
  onOpenArchive?: (archiveId: string) => void;
}) {
  const {t} = useI18n();
  const {colors} = useTheme();
  const [coverSource, setCoverSource] = useState<FastImageSource | null>(null);

  useEffect(() => {
    let cancelled = false;
    if (!attachment.coverAssetId) {
      setCoverSource(null);
      return;
    }
    buildAuthorizedAssetImageSource(attachment.coverAssetId)
      .then(source => {
        if (!cancelled) setCoverSource(source);
      })
      .catch(() => undefined);
    return () => {
      cancelled = true;
    };
  }, [attachment.coverAssetId]);

  const styles = useMemo(
    () =>
      StyleSheet.create({
        card: {
          backgroundColor: colors.surfaceMuted,
          borderColor: colors.border,
          borderRadius: radius.md,
          borderWidth: StyleSheet.hairlineWidth,
          flexDirection: 'row',
          gap: spacing.sm,
          padding: spacing.sm,
        },
        coverWrap: {
          aspectRatio: 0.72,
          backgroundColor: colors.border,
          borderRadius: radius.sm,
          overflow: 'hidden',
          width: 56,
        },
        cover: {height: '100%', width: '100%'},
        body: {flex: 1, gap: 2, justifyContent: 'center'},
        title: {color: colors.text, fontSize: 13, fontWeight: '700'},
        summary: {color: colors.textMuted, fontSize: 11},
        meta: {color: colors.textMuted, fontSize: 11},
      }),
    [colors],
  );

  return (
    <TouchableOpacity
      accessibilityRole="button"
      accessibilityLabel={attachment.title || attachment.id}
      activeOpacity={0.82}
      onPress={() => onOpenArchive?.(attachment.id)}
      style={styles.card}>
      <View style={styles.coverWrap}>
        {coverSource ? (
          <FastImage source={coverSource} resizeMode={FastImage.resizeMode.cover} style={styles.cover} />
        ) : null}
      </View>
      <View style={styles.body}>
        <Text numberOfLines={2} style={styles.title}>
          {attachment.title || attachment.id}
        </Text>
        {attachment.summary ? (
          <Text numberOfLines={2} style={styles.summary}>
            {attachment.summary}
          </Text>
        ) : null}
        <Text numberOfLines={1} style={styles.meta}>
          {attachment.pagecount > 0 ? t('source.pages', {count: attachment.pagecount}) : ''}
          {attachment.tags ? ` · ${attachment.tags}` : ''}
        </Text>
      </View>
    </TouchableOpacity>
  );
}

export function AssistantPanel({onOpenArchive, pageContext = ''}: Props) {
  const assistant = useAssistant();
  const {t} = useI18n();
  const {colors} = useTheme();
  const insets = useSafeAreaInsets();
  const [input, setInput] = useState('');
  const [openProcessIds, setOpenProcessIds] = useState<Record<string, boolean>>({});
  const scrollRef = useRef<React.ComponentRef<typeof ScrollView>>(null);

  const styles = useMemo(
    () =>
      StyleSheet.create({
        modal: {backgroundColor: colors.background, flex: 1},
        header: {
          alignItems: 'center',
          borderBottomColor: colors.border,
          borderBottomWidth: StyleSheet.hairlineWidth,
          flexDirection: 'row',
          gap: spacing.sm,
          paddingHorizontal: spacing.lg,
          paddingVertical: spacing.md,
        },
        headerInfo: {flex: 1, gap: 2},
        headerTitleRow: {alignItems: 'center', flexDirection: 'row', gap: spacing.xs},
        title: {color: colors.text, fontSize: 17, fontWeight: '800'},
        model: {color: colors.textMuted, fontSize: 11},
        iconButton: {
          alignItems: 'center',
          borderRadius: 18,
          height: 36,
          justifyContent: 'center',
          width: 36,
        },
        body: {flex: 1},
        bodyContent: {gap: spacing.md, padding: spacing.lg},
        empty: {
          alignItems: 'center',
          gap: spacing.sm,
          justifyContent: 'center',
          paddingHorizontal: spacing.xl,
          paddingVertical: spacing.xl * 2,
        },
        emptyIcon: {
          alignItems: 'center',
          backgroundColor: colors.primaryMuted,
          borderRadius: 24,
          height: 48,
          justifyContent: 'center',
          width: 48,
        },
        emptyTitle: {color: colors.text, fontSize: 16, fontWeight: '800'},
        emptyHint: {color: colors.textMuted, fontSize: 13, lineHeight: 19, textAlign: 'center'},
        suggestions: {gap: spacing.sm, marginTop: spacing.sm, width: '100%'},
        suggestion: {
          backgroundColor: colors.surface,
          borderColor: colors.border,
          borderRadius: radius.md,
          borderWidth: StyleSheet.hairlineWidth,
          paddingHorizontal: spacing.md,
          paddingVertical: spacing.sm,
        },
        suggestionText: {color: colors.textMuted, fontSize: 12, lineHeight: 17},
        userRow: {alignItems: 'flex-end'},
        userBubble: {
          backgroundColor: colors.surfaceMuted,
          borderRadius: 16,
          maxWidth: '88%',
          paddingHorizontal: spacing.md,
          paddingVertical: spacing.sm,
        },
        userText: {color: colors.text, fontSize: 14, lineHeight: 20},
        assistantRow: {flexDirection: 'row', gap: spacing.sm},
        avatar: {
          alignItems: 'center',
          backgroundColor: colors.primaryMuted,
          borderRadius: 12,
          height: 24,
          justifyContent: 'center',
          marginTop: 2,
          width: 24,
        },
        assistantBody: {flex: 1, gap: spacing.sm, minWidth: 0},
        processToggle: {
          alignItems: 'center',
          flexDirection: 'row',
          gap: 6,
          paddingVertical: 2,
        },
        processSummary: {color: colors.textMuted, flex: 1, fontSize: 12},
        processSteps: {
          borderLeftColor: colors.border,
          borderLeftWidth: 1,
          gap: spacing.sm,
          marginTop: spacing.xs,
          paddingLeft: spacing.sm,
        },
        stepRow: {flexDirection: 'row', gap: 6},
        stepBody: {flex: 1},
        stepLabel: {color: colors.textMuted, fontSize: 11},
        stepCode: {color: colors.textMuted, fontFamily: 'monospace', fontSize: 10, marginTop: 2},
        stepDetails: {color: colors.textMuted, fontSize: 10, marginTop: 2},
        stepResult: {
          backgroundColor: colors.surfaceMuted,
          borderRadius: radius.sm,
          color: colors.textMuted,
          fontFamily: 'monospace',
          fontSize: 10,
          marginTop: 4,
          maxHeight: 120,
          padding: spacing.sm,
        },
        errorText: {color: colors.danger, fontSize: 12},
        attachments: {gap: spacing.sm},
        attachmentsTitle: {color: colors.textMuted, fontSize: 11, fontWeight: '700'},
        toolCalls: {color: colors.textMuted, fontSize: 11},
        footer: {
          borderTopColor: colors.border,
          borderTopWidth: StyleSheet.hairlineWidth,
          gap: spacing.xs,
          paddingHorizontal: spacing.lg,
          paddingTop: spacing.sm,
        },
        errorBanner: {color: colors.danger, fontSize: 12, marginBottom: spacing.xs},
        composer: {
          alignItems: 'flex-end',
          backgroundColor: colors.surface,
          borderColor: colors.borderStrong,
          borderRadius: 20,
          borderWidth: StyleSheet.hairlineWidth,
          flexDirection: 'row',
          gap: spacing.sm,
          paddingHorizontal: spacing.md,
          paddingVertical: spacing.xs,
        },
        input: {
          color: colors.text,
          flex: 1,
          fontSize: 14,
          maxHeight: 120,
          minHeight: 40,
          paddingVertical: spacing.xs,
        },
        sendButton: {
          alignItems: 'center',
          backgroundColor: colors.primary,
          borderRadius: 18,
          height: 36,
          justifyContent: 'center',
          width: 36,
        },
        sendButtonDisabled: {opacity: 0.45},
        cancelButton: {
          alignItems: 'center',
          backgroundColor: colors.surfaceMuted,
          borderRadius: 18,
          height: 36,
          justifyContent: 'center',
          width: 36,
        },
        disclaimer: {color: colors.textMuted, fontSize: 10, textAlign: 'center'},
      }),
    [colors],
  );

  useEffect(() => {
    const timer = setTimeout(() => {
      scrollRef.current?.scrollToEnd?.({animated: true});
    }, 60);
    return () => clearTimeout(timer);
  }, [assistant.messages, assistant.sending]);

  const toolLabel = (name?: string) => {
    if (!name) return '';
    const key = `assistant.tools.${name}`;
    const label = t(key as any);
    return label === key ? name : label;
  };

  async function send() {
    const text = input.trim();
    if (!text || assistant.sending) return;
    setInput('');
    await assistant.sendMessage(text, pageContext);
  }

  function renderMessage(message: AssistantMessage) {
    if (message.role === 'user') {
      return (
        <View key={message.id} style={styles.userRow}>
          <View style={styles.userBubble}>
            <Text style={styles.userText}>{message.content}</Text>
          </View>
        </View>
      );
    }
    const steps = message.steps ?? [];
    const runningStep = [...steps].reverse().find(step => step.status === 'running');
    const hasErrorStep = steps.some(step => step.status === 'error');
    const processSummary = message.pending
      ? runningStep?.kind === 'tool'
        ? t('assistant.runningTool', {tool: toolLabel(runningStep.tool)})
        : t('assistant.thinking')
      : t('assistant.processSummary', {count: String(steps.length)});
    const processOpen = Boolean(openProcessIds[message.id]);

    return (
      <View key={message.id} style={styles.assistantRow}>
        <View style={styles.avatar}>
          <Sparkles color={colors.primary} size={14} />
        </View>
        <View style={styles.assistantBody}>
          {steps.length > 0 || message.pending ? (
            <View>
              {steps.length > 0 ? (
                <>
                  <TouchableOpacity
                    accessibilityRole="button"
                    accessibilityLabel={processSummary}
                    onPress={() =>
                      setOpenProcessIds(prev => ({...prev, [message.id]: !prev[message.id]}))
                    }
                    style={styles.processToggle}>
                    {message.pending ? (
                      <LoaderCircle color={colors.textMuted} size={14} />
                    ) : hasErrorStep ? (
                      <XCircle color={colors.danger} size={14} />
                    ) : (
                      <CheckCircle color={colors.success} size={14} />
                    )}
                    <Text numberOfLines={1} style={styles.processSummary}>
                      {processSummary}
                    </Text>
                    <ChevronDown color={colors.textMuted} size={14} />
                  </TouchableOpacity>
                  {processOpen ? (
                    <View style={styles.processSteps}>
                      {steps.map(step => (
                        <View key={step.id} style={styles.stepRow}>
                          {step.status === 'running' ? (
                            <LoaderCircle color={colors.textMuted} size={12} />
                          ) : step.status === 'done' ? (
                            <CheckCircle color={colors.success} size={12} />
                          ) : (
                            <XCircle color={colors.danger} size={12} />
                          )}
                          <View style={styles.stepBody}>
                            <Text style={styles.stepLabel}>
                              {step.kind === 'thinking'
                                ? step.status === 'running'
                                  ? t('assistant.stepThinking', {round: String(step.round)})
                                  : t('assistant.stepThought', {round: String(step.round)})
                                : t('assistant.stepToolCall', {
                                    round: String(step.round),
                                    tool: toolLabel(step.tool),
                                  })}
                              {step.status === 'error' ? ` · ${t('assistant.stepFailed')}` : ''}
                            </Text>
                            {step.arguments ? (
                              <Text numberOfLines={2} style={styles.stepCode}>
                                {step.arguments}
                              </Text>
                            ) : null}
                            {step.resultPreview ? (
                              <>
                                <Text style={styles.stepDetails}>{t('assistant.stepDetails')}</Text>
                                <Text numberOfLines={8} style={styles.stepResult}>
                                  {step.resultPreview}
                                </Text>
                              </>
                            ) : null}
                          </View>
                        </View>
                      ))}
                    </View>
                  ) : null}
                </>
              ) : (
                <View style={styles.processToggle}>
                  <LoaderCircle color={colors.textMuted} size={14} />
                  <Text style={styles.processSummary}>{t('assistant.thinking')}</Text>
                </View>
              )}
            </View>
          ) : null}

          {message.content.length > 0 ? <MarkdownText content={message.content} /> : null}

          {(() => {
            const archiveAttachments = (message.attachments ?? []).filter(
              attachment => attachment.kind === 'archive',
            );
            if (archiveAttachments.length === 0) return null;
            return (
              <View style={styles.attachments}>
                <Text style={styles.attachmentsTitle}>
                  {t('assistant.attachmentsTitle', {count: String(archiveAttachments.length)})}
                </Text>
                {archiveAttachments.map(attachment => (
                  <AttachmentCard
                    key={`${attachment.kind}:${attachment.id}`}
                    attachment={attachment}
                    onOpenArchive={onOpenArchive}
                  />
                ))}
              </View>
            );
          })()}

          {message.error ? <Text style={styles.errorText}>{message.error}</Text> : null}

          {message.toolCalls &&
          message.toolCalls.length > 0 &&
          (!message.steps || message.steps.length === 0) ? (
            <Text style={styles.toolCalls}>
              {t('assistant.toolCalls', {
                tools: message.toolCalls.map(name => toolLabel(name)).join(', '),
              })}
            </Text>
          ) : null}
        </View>
      </View>
    );
  }

  const suggestions = [
    t('assistant.suggestion1'),
    t('assistant.suggestion2'),
    t('assistant.suggestion3'),
    t('assistant.suggestion4'),
  ];

  return (
    <Modal
      animationType="slide"
      onRequestClose={assistant.closePanel}
      presentationStyle="fullScreen"
      visible={assistant.open}>
      <View
        style={[
          styles.modal,
          {paddingTop: insets.top, paddingBottom: Math.max(insets.bottom, spacing.sm)},
        ]}>
        <View style={styles.header}>
          <View style={styles.headerInfo}>
            <View style={styles.headerTitleRow}>
              <Sparkles color={colors.primary} size={17} />
              <Text style={styles.title}>{t('assistant.title')}</Text>
            </View>
            {assistant.model ? <Text style={styles.model}>{assistant.model}</Text> : null}
          </View>
          <TouchableOpacity
            accessibilityRole="button"
            accessibilityLabel={t('assistant.clear')}
            disabled={assistant.messages.length === 0}
            onPress={() => {
              assistant.clearMessages();
              setOpenProcessIds({});
            }}
            style={[styles.iconButton, assistant.messages.length === 0 && styles.sendButtonDisabled]}>
            <Trash2 color={colors.textMuted} size={18} />
          </TouchableOpacity>
          <TouchableOpacity
            accessibilityRole="button"
            accessibilityLabel={t('assistant.close')}
            onPress={assistant.closePanel}
            style={styles.iconButton}>
            <X color={colors.text} size={20} />
          </TouchableOpacity>
        </View>

        <ScrollView
          ref={scrollRef}
          style={styles.body}
          contentContainerStyle={styles.bodyContent}
          onContentSizeChange={() => scrollRef.current?.scrollToEnd?.({animated: false})}
          keyboardShouldPersistTaps="handled">
          {assistant.messages.length === 0 ? (
            <View style={styles.empty}>
              <View style={styles.emptyIcon}>
                <Sparkles color={colors.primary} size={24} />
              </View>
              <Text style={styles.emptyTitle}>{t('assistant.emptyTitle')}</Text>
              <Text style={styles.emptyHint}>{t('assistant.emptyHint')}</Text>
              <View style={styles.suggestions}>
                {suggestions.map(suggestion => (
                  <TouchableOpacity
                    key={suggestion}
                    accessibilityRole="button"
                    accessibilityLabel={suggestion}
                    onPress={() => setInput(suggestion)}
                    style={styles.suggestion}>
                    <Text style={styles.suggestionText}>{suggestion}</Text>
                  </TouchableOpacity>
                ))}
              </View>
            </View>
          ) : (
            assistant.messages.map(renderMessage)
          )}
        </ScrollView>

        <View style={styles.footer}>
          {assistant.error && assistant.messages.length === 0 ? (
            <Text style={styles.errorBanner}>{assistant.error}</Text>
          ) : null}
          <View style={styles.composer}>
            <TextInput
              accessibilityLabel={t('assistant.inputPlaceholder')}
              multiline
              placeholder={t('assistant.inputPlaceholder')}
              placeholderTextColor={colors.textMuted}
              value={input}
              onChangeText={setInput}
              style={styles.input}
            />
            {assistant.sending ? (
              <TouchableOpacity
                accessibilityRole="button"
                accessibilityLabel={t('common.cancel')}
                onPress={assistant.cancel}
                style={styles.cancelButton}>
                <Square color={colors.text} size={14} />
              </TouchableOpacity>
            ) : (
              <TouchableOpacity
                accessibilityRole="button"
                accessibilityLabel={t('assistant.send')}
                disabled={!input.trim() || !assistant.available}
                onPress={() => {
                  send().catch(() => undefined);
                }}
                style={[
                  styles.sendButton,
                  (!input.trim() || !assistant.available) && styles.sendButtonDisabled,
                ]}>
                <SendHorizontal color={colors.white} size={17} />
              </TouchableOpacity>
            )}
          </View>
          <Text style={styles.disclaimer}>{t('assistant.disclaimer')}</Text>
        </View>
      </View>
    </Modal>
  );
}
