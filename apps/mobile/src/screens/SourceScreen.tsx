import React, {useCallback, useEffect, useMemo, useRef, useState} from 'react';
import {
  ActivityIndicator,
  Alert,
  FlatList,
  ScrollView,
  StyleSheet,
  Text,
  TextInput,
  TouchableOpacity,
  View,
  useWindowDimensions,
} from 'react-native';
import FastImage from '@d11/react-native-fast-image';
import type {NativeStackScreenProps} from '@react-navigation/native-stack';
import {useSafeAreaInsets} from 'react-native-safe-area-context';
import {
  ArrowLeft,
  Check,
  ChevronLeft,
  ChevronRight,
  FolderPlus,
  Globe,
  RefreshCw,
  Search,
  Square,
  X,
} from 'lucide-react-native';

import {
  SourceLibraryService,
  SourcePluginService,
  sourceIdFromSourceItem,
  type SourceFilter,
  type SourceItem,
  type SourcePluginSummary,
} from '../api/source';
import {CategoryPickerModal} from '../components/CategoryPickerModal';
import {useI18n} from '../i18n';
import {spacing, radius} from '../theme/colors';
import {useTheme} from '../theme/ThemeContext';
import type {Archive, Tankoubon} from '../types/api';
import type {RootStackParamList} from '../navigation/types';

type Props = NativeStackScreenProps<RootStackParamList, 'Source'>;

function sourceItemToArchive(item: SourceItem): Archive {
  return {
    arcid: sourceIdFromSourceItem(item),
    title: item.title || item.remote_id,
    filename: '',
    description: item.description || item.subtitle || '',
    tags: Array.isArray(item.tags) ? item.tags.join(', ') : '',
    pagecount: item.page_count || 0,
    progress: 0,
    isnew: true,
    archivetype: 'image',
    lastreadtime: 0,
    size: 0,
    assets: {},
    cover_url: item.cover || undefined,
  };
}

function sourceItemToTankoubon(item: SourceItem): Tankoubon {
  return {
    tankoubon_id: sourceIdFromSourceItem(item),
    title: item.title || item.remote_id,
    description: item.description || item.subtitle || '',
    children: (item.children || [])
      .map(child => sourceIdFromSourceItem(child))
      .filter(Boolean),
    cover_url: item.cover || undefined,
  };
}

export function SourceScreen({navigation}: Props) {
  const {t} = useI18n();
  const {colors} = useTheme();
  const insets = useSafeAreaInsets();
  const {width} = useWindowDimensions();

  const [plugins, setPlugins] = useState<SourcePluginSummary[]>([]);
  const [loadingPlugins, setLoadingPlugins] = useState(true);
  const [pluginsError, setPluginsError] = useState('');
  const [selectedPlugin, setSelectedPlugin] = useState('');

  const [items, setItems] = useState<SourceItem[]>([]);
  const [loadingItems, setLoadingItems] = useState(false);
  const [hasSearched, setHasSearched] = useState(false);
  const [browseError, setBrowseError] = useState('');
  const [searchQuery, setSearchQuery] = useState('');
  const [currentPage, setCurrentPage] = useState(1);
  const [hasNextPage, setHasNextPage] = useState(false);

  const [filterSchema, setFilterSchema] = useState<SourceFilter[]>([]);
  const [filterValues, setFilterValues] = useState<Record<string, unknown>>({});

  const [selectionMode, setSelectionMode] = useState(false);
  const [selectedIds, setSelectedIds] = useState<Set<string>>(new Set());

  const [libraryDialogOpen, setLibraryDialogOpen] = useState(false);
  const [libraryDialogItems, setLibraryDialogItems] = useState<SourceItem[]>([]);
  const [libraryDialogCategoryId, setLibraryDialogCategoryId] = useState<number | undefined>();
  const [librarySubmitting, setLibrarySubmitting] = useState(false);

  const browseRequestId = useRef(0);
  const filtersRequestId = useRef(0);
  const prevPluginRef = useRef('');
  const initialPluginAppliedRef = useRef(false);

  const itemWidth = Math.floor((width - spacing.lg * 2 - spacing.md) / 2);

  const styles = useMemo(
    () =>
      StyleSheet.create({
        header: {
          alignItems: 'flex-start',
          flexDirection: 'row',
          gap: spacing.md,
          justifyContent: 'space-between',
        },
        backButton: {
          alignItems: 'center',
          backgroundColor: colors.surface,
          borderColor: colors.border,
          borderRadius: 20,
          borderWidth: StyleSheet.hairlineWidth,
          height: 40,
          justifyContent: 'center',
          width: 40,
        },
        titleBlock: {flex: 1, gap: 2},
        title: {color: colors.text, fontSize: 24, fontWeight: '800'},
        subtitle: {color: colors.textMuted, fontSize: 13, lineHeight: 18},
        headerActions: {flexDirection: 'row', gap: spacing.sm},
        smallButton: {
          alignItems: 'center',
          backgroundColor: colors.surface,
          borderColor: colors.border,
          borderRadius: radius.md,
          borderWidth: StyleSheet.hairlineWidth,
          flexDirection: 'row',
          gap: 4,
          paddingHorizontal: spacing.sm,
          paddingVertical: spacing.xs,
        },
        smallButtonPrimary: {backgroundColor: colors.primary, borderColor: colors.primary},
        smallButtonText: {color: colors.text, fontSize: 12, fontWeight: '700'},
        smallButtonTextPrimary: {color: colors.white},
        chipsRow: {flexDirection: 'row', gap: spacing.sm, paddingVertical: spacing.xs},
        chip: {
          backgroundColor: colors.surface,
          borderColor: colors.border,
          borderRadius: 16,
          borderWidth: StyleSheet.hairlineWidth,
          paddingHorizontal: spacing.md,
          paddingVertical: spacing.xs,
        },
        chipActive: {backgroundColor: colors.primary, borderColor: colors.primary},
        chipText: {color: colors.text, fontSize: 12, fontWeight: '700'},
        chipTextActive: {color: colors.white},
        searchRow: {flexDirection: 'row', gap: spacing.sm},
        searchInput: {
          backgroundColor: colors.surface,
          borderColor: colors.border,
          borderRadius: radius.md,
          borderWidth: StyleSheet.hairlineWidth,
          color: colors.text,
          flex: 1,
          fontSize: 14,
          minHeight: 42,
          paddingHorizontal: spacing.md,
        },
        searchButton: {
          alignItems: 'center',
          backgroundColor: colors.primary,
          borderRadius: radius.md,
          flexDirection: 'row',
          gap: 4,
          justifyContent: 'center',
          paddingHorizontal: spacing.md,
        },
        searchButtonText: {color: colors.white, fontSize: 13, fontWeight: '800'},
        filterRow: {
          alignItems: 'center',
          flexDirection: 'row',
          gap: spacing.xs,
          paddingRight: spacing.md,
        },
        filterLabel: {color: colors.textMuted, fontSize: 11, fontWeight: '700'},
        filterInput: {
          backgroundColor: colors.surface,
          borderColor: colors.border,
          borderRadius: radius.sm,
          borderWidth: StyleSheet.hairlineWidth,
          color: colors.text,
          fontSize: 12,
          minHeight: 34,
          minWidth: 90,
          paddingHorizontal: spacing.sm,
          paddingVertical: spacing.xs,
        },
        filterRangeInput: {minWidth: 64, width: 64},
        sectionGap: {gap: spacing.sm, marginBottom: spacing.md},
        grid: {gap: spacing.md, paddingBottom: 120},
        card: {
          backgroundColor: colors.surface,
          borderColor: colors.border,
          borderRadius: radius.md,
          borderWidth: StyleSheet.hairlineWidth,
          overflow: 'hidden',
          width: itemWidth,
        },
        coverWrap: {
          aspectRatio: 0.72,
          backgroundColor: colors.surfaceMuted,
          justifyContent: 'center',
        },
        cover: {height: '100%', width: '100%'},
        coverPlaceholder: {alignItems: 'center', justifyContent: 'center'},
        coverPlaceholderText: {color: colors.textMuted, fontSize: 12},
        badge: {
          backgroundColor: colors.primary,
          borderRadius: 4,
          left: 8,
          paddingHorizontal: 6,
          paddingVertical: 2,
          position: 'absolute',
          top: 8,
        },
        badgeText: {color: colors.white, fontSize: 10, fontWeight: '800'},
        cardBody: {gap: 4, padding: spacing.sm},
        cardTitle: {color: colors.text, fontSize: 14, fontWeight: '700', lineHeight: 18},
        cardMeta: {color: colors.textMuted, fontSize: 12},
        cardTags: {color: colors.textMuted, fontSize: 11},
        cardAction: {
          alignItems: 'center',
          backgroundColor: 'rgba(0,0,0,0.55)',
          borderRadius: 16,
          height: 32,
          justifyContent: 'center',
          position: 'absolute',
          right: 8,
          top: 8,
          width: 32,
        },
        cardActionSelected: {backgroundColor: colors.primary},
        empty: {
          alignItems: 'center',
          gap: spacing.sm,
          paddingHorizontal: spacing.lg,
          paddingVertical: spacing.xl * 2,
        },
        emptyText: {color: colors.textMuted, fontSize: 14, textAlign: 'center'},
        emptyTitle: {color: colors.text, fontSize: 16, fontWeight: '700', textAlign: 'center'},
        pagination: {
          alignItems: 'center',
          flexDirection: 'row',
          gap: spacing.md,
          justifyContent: 'center',
          paddingVertical: spacing.lg,
        },
        pageButton: {
          alignItems: 'center',
          backgroundColor: colors.surface,
          borderColor: colors.border,
          borderRadius: radius.md,
          borderWidth: StyleSheet.hairlineWidth,
          flexDirection: 'row',
          gap: 4,
          paddingHorizontal: spacing.md,
          paddingVertical: spacing.sm,
        },
        pageButtonDisabled: {opacity: 0.45},
        pageButtonText: {color: colors.text, fontSize: 13, fontWeight: '700'},
        pageText: {color: colors.textMuted, fontSize: 13},
        selectionBarWrap: {
          bottom: 0,
          left: 0,
          paddingHorizontal: spacing.lg,
          position: 'absolute',
          right: 0,
        },
        selectionBar: {
          alignItems: 'center',
          backgroundColor: colors.surface,
          borderColor: colors.border,
          borderRadius: 24,
          borderWidth: StyleSheet.hairlineWidth,
          elevation: 6,
          flexDirection: 'row',
          gap: spacing.sm,
          justifyContent: 'space-between',
          paddingHorizontal: spacing.md,
          paddingVertical: spacing.sm,
          shadowColor: '#000',
          shadowOpacity: 0.15,
          shadowRadius: 12,
        },
        selectionButton: {
          alignItems: 'center',
          flexDirection: 'row',
          gap: 4,
          paddingHorizontal: spacing.sm,
          paddingVertical: spacing.xs,
        },
        selectionButtonText: {color: colors.text, fontSize: 12, fontWeight: '700'},
        selectionButtonPrimaryText: {color: colors.primary, fontSize: 12, fontWeight: '800'},
        selectionCount: {color: colors.text, fontSize: 12, fontWeight: '800'},
        disabled: {opacity: 0.5},
      }),
    [colors, itemWidth],
  );

  const performBrowse = useCallback(
    async (
      plugin: string,
      query: string,
      page: number,
      options?: {sort?: string; filters?: Record<string, unknown>},
    ) => {
      if (!plugin) return;
      const sort = options?.sort ?? 'date';
      const filters = options?.filters ?? filterValues;
      const requestId = browseRequestId.current + 1;
      browseRequestId.current = requestId;
      setLoadingItems(true);
      setHasSearched(true);
      setBrowseError('');
      const trimmedQuery = query.trim();
      const result = trimmedQuery
        ? await SourcePluginService.search(plugin, trimmedQuery, page, {sort, ...filters})
        : await SourcePluginService.home(plugin, {page, sort, ...filters});
      if (requestId !== browseRequestId.current) return;
      if (result.success && result.data?.items) {
        setItems(result.data.items);
        setHasNextPage(result.data.next_page != null);
        setBrowseError('');
      } else {
        setItems([]);
        setHasNextPage(false);
        setBrowseError(result.error || t('source.loadFailed'));
      }
      setLoadingItems(false);
    },
    [filterValues, t],
  );

  useEffect(() => {
    let cancelled = false;
    setLoadingPlugins(true);
    setPluginsError('');
    SourcePluginService.listSourcePlugins()
      .then(data => {
        if (cancelled) return;
        const enabled = (Array.isArray(data) ? data : []).filter(plugin => plugin.enabled);
        setPlugins(enabled);
        if (enabled.length > 0) {
          setSelectedPlugin(prev =>
            prev && enabled.some(plugin => plugin.namespace === prev)
              ? prev
              : enabled[0].namespace,
          );
        }
      })
      .catch(error => {
        if (!cancelled) {
          setPluginsError(error instanceof Error ? error.message : t('source.loadPluginsFailed'));
        }
      })
      .finally(() => {
        if (!cancelled) setLoadingPlugins(false);
      });
    return () => {
      cancelled = true;
    };
  }, [t]);

  useEffect(() => {
    if (!selectedPlugin || loadingPlugins) return;
    if (prevPluginRef.current === selectedPlugin) return;
    prevPluginRef.current = selectedPlugin;
    const isInitial = !initialPluginAppliedRef.current;
    initialPluginAppliedRef.current = true;
    if (!isInitial) {
      setCurrentPage(1);
      setHasNextPage(false);
      setItems([]);
      setSearchQuery('');
      setFilterValues({});
      setSelectionMode(false);
      setSelectedIds(new Set());
    }
    const filterRequestId = filtersRequestId.current + 1;
    filtersRequestId.current = filterRequestId;
    SourcePluginService.getFilters(selectedPlugin)
      .then(result => {
        if (filterRequestId !== filtersRequestId.current) return;
        setFilterSchema(result.success && result.filters ? result.filters : []);
      })
      .catch(() => {
        if (filterRequestId === filtersRequestId.current) setFilterSchema([]);
      });
    performBrowse(selectedPlugin, '', 1, {sort: 'date', filters: {}}).catch(() => {
      setLoadingItems(false);
    });
  }, [loadingPlugins, performBrowse, selectedPlugin]);

  const selectedItems = useMemo(
    () => items.filter(item => selectedIds.has(sourceIdFromSourceItem(item))),
    [items, selectedIds],
  );

  function enterSelectionMode() {
    setSelectionMode(true);
    setSelectedIds(new Set());
  }

  function exitSelectionMode() {
    setSelectionMode(false);
    setSelectedIds(new Set());
  }

  function toggleSelect(item: SourceItem) {
    const key = sourceIdFromSourceItem(item);
    setSelectedIds(prev => {
      const next = new Set(prev);
      if (next.has(key)) next.delete(key);
      else next.add(key);
      return next;
    });
  }

  function selectAll() {
    setSelectedIds(new Set(items.map(sourceIdFromSourceItem)));
  }

  function openCategoryDialogForItems(targets: SourceItem[]) {
    if (targets.length === 0 || librarySubmitting) return;
    setLibraryDialogItems(targets);
    setLibraryDialogCategoryId(undefined);
    setLibraryDialogOpen(true);
    if (targets.length === 1) {
      const sourceId = sourceIdFromSourceItem(targets[0]);
      SourceLibraryService.getBySourceId(sourceId)
        .then(existing => {
          if (existing) setLibraryDialogCategoryId(existing.category_id);
        })
        .catch(() => undefined);
    }
  }

  async function handleConfirmAdd(categoryId: number) {
    const targets = libraryDialogItems;
    if (targets.length === 0 || librarySubmitting) return;
    setLibrarySubmitting(true);
    let successCount = 0;
    let lastError = '';
    for (const item of targets) {
      const result = await SourceLibraryService.upsert({
        source_namespace: item.source_namespace,
        remote_id: item.remote_id,
        kind: item.kind,
        category_id: categoryId,
        title: item.title || item.remote_id,
        description: item.description || item.subtitle || '',
        tags: item.tags || [],
        cover: item.cover || '',
        page_count: item.page_count || 0,
      });
      if (result.success) successCount += 1;
      else if (!lastError) lastError = result.error || '';
    }
    setLibrarySubmitting(false);
    if (successCount > 0) {
      if (targets.length === 1) {
        const title = targets[0].title || targets[0].remote_id;
        Alert.alert(t('common.success'), t('source.addedToCategory', {title}));
      } else {
        Alert.alert(t('common.success'), t('source.addedCount', {count: successCount}));
      }
      setLibraryDialogOpen(false);
      exitSelectionMode();
    }
    if (successCount < targets.length) {
      Alert.alert(
        t('common.error'),
        lastError || t('source.addFailed'),
      );
    }
  }

  function openItem(item: SourceItem) {
    if (selectionMode) {
      toggleSelect(item);
      return;
    }
    if (item.kind === 'tankoubon') {
      navigation.push('TankoubonDetail', {
        tankoubonId: sourceIdFromSourceItem(item),
        tankoubon: sourceItemToTankoubon(item),
      });
    } else {
      navigation.push('ArchiveDetail', {
        archiveId: sourceIdFromSourceItem(item),
        archive: sourceItemToArchive(item),
      });
    }
  }

  function applyFilters(next: Record<string, unknown>) {
    setFilterValues(next);
    setCurrentPage(1);
    performBrowse(selectedPlugin, searchQuery.trim(), 1, {sort: 'date', filters: next}).catch(
      () => setLoadingItems(false),
    );
  }

  function handleSearch(page = 1) {
    setCurrentPage(page);
    performBrowse(selectedPlugin, searchQuery.trim(), page, {
      sort: 'date',
      filters: filterValues,
    }).catch(() => setLoadingItems(false));
  }

  function refresh() {
    performBrowse(selectedPlugin, searchQuery.trim(), currentPage, {
      sort: 'date',
      filters: filterValues,
    }).catch(() => setLoadingItems(false));
  }

  function changePage(next: number) {
    if (next < 1) return;
    setCurrentPage(next);
    performBrowse(selectedPlugin, searchQuery.trim(), next, {
      sort: 'date',
      filters: filterValues,
    }).catch(() => setLoadingItems(false));
  }

  function renderFilter(filter: SourceFilter) {
    const val = filterValues[filter.key];
    if (filter.type === 'tabs' || filter.type === 'select') {
      const current = String(val ?? '');
      return (
        <View key={filter.key} style={styles.filterRow}>
          <Text style={styles.filterLabel}>{filter.label}</Text>
          <TouchableOpacity
            accessibilityRole="button"
            accessibilityLabel={`${filter.label} ${t('source.all')}`}
            onPress={() => applyFilters({...filterValues, [filter.key]: ''})}
            style={[styles.chip, current === '' && styles.chipActive]}>
            <Text style={[styles.chipText, current === '' && styles.chipTextActive]}>
              {t('source.all')}
            </Text>
          </TouchableOpacity>
          {(filter.options || []).map(option => {
            const active = current === option.value;
            return (
              <TouchableOpacity
                key={option.value}
                accessibilityRole="button"
                accessibilityLabel={`${filter.label} ${option.label}`}
                onPress={() => applyFilters({...filterValues, [filter.key]: option.value})}
                style={[styles.chip, active && styles.chipActive]}>
                <Text style={[styles.chipText, active && styles.chipTextActive]}>
                  {option.label}
                </Text>
              </TouchableOpacity>
            );
          })}
        </View>
      );
    }
    if (filter.type === 'multi-select') {
      const currentSet = new Set(
        typeof val === 'string' && val.trim() ? val.split(',').filter(Boolean) : [],
      );
      return (
        <View key={filter.key} style={styles.filterRow}>
          <Text style={styles.filterLabel}>{filter.label}</Text>
          {(filter.options || []).map(option => {
            const active = currentSet.has(option.value);
            return (
              <TouchableOpacity
                key={option.value}
                accessibilityRole="button"
                accessibilityLabel={`${filter.label} ${option.label}`}
                onPress={() => {
                  const nextSet = new Set(currentSet);
                  if (active) nextSet.delete(option.value);
                  else nextSet.add(option.value);
                  applyFilters({...filterValues, [filter.key]: Array.from(nextSet).join(',')});
                }}
                style={[styles.chip, active && styles.chipActive]}>
                <Text style={[styles.chipText, active && styles.chipTextActive]}>
                  {option.label}
                </Text>
              </TouchableOpacity>
            );
          })}
        </View>
      );
    }
    if (filter.type === 'toggle') {
      const active = Boolean(val);
      return (
        <View key={filter.key} style={styles.filterRow}>
          <TouchableOpacity
            accessibilityRole="button"
            accessibilityLabel={filter.label}
            onPress={() => applyFilters({...filterValues, [filter.key]: active ? '' : '1'})}
            style={[styles.chip, active && styles.chipActive]}>
            <Text style={[styles.chipText, active && styles.chipTextActive]}>
              {filter.label}
            </Text>
          </TouchableOpacity>
        </View>
      );
    }
    if (filter.type === 'text') {
      return (
        <View key={filter.key} style={styles.filterRow}>
          <TextInput
            accessibilityLabel={filter.label}
            placeholder={filter.label}
            placeholderTextColor={colors.textMuted}
            value={String(val ?? '')}
            onChangeText={text => setFilterValues(prev => ({...prev, [filter.key]: text}))}
            onSubmitEditing={() => {
              const next = {...filterValues, [filter.key]: String(filterValues[filter.key] ?? '')};
              applyFilters(next);
            }}
            style={styles.filterInput}
          />
        </View>
      );
    }
    if (filter.type === 'range') {
      const raw = typeof val === 'string' ? val : '';
      const [min = '', max = ''] = raw.split(',');
      return (
        <View key={filter.key} style={styles.filterRow}>
          <Text style={styles.filterLabel}>{filter.label}</Text>
          <TextInput
            accessibilityLabel={`${filter.label} ${t('source.min')}`}
            placeholder={t('source.min')}
            placeholderTextColor={colors.textMuted}
            keyboardType="numeric"
            value={min}
            onChangeText={text =>
              setFilterValues(prev => ({...prev, [filter.key]: `${text},${max}`}))
            }
            style={[styles.filterInput, styles.filterRangeInput]}
          />
          <Text style={styles.filterLabel}>-</Text>
          <TextInput
            accessibilityLabel={`${filter.label} ${t('source.max')}`}
            placeholder={t('source.max')}
            placeholderTextColor={colors.textMuted}
            keyboardType="numeric"
            value={max}
            onChangeText={text =>
              setFilterValues(prev => ({...prev, [filter.key]: `${min},${text}`}))
            }
            onSubmitEditing={() => applyFilters({...filterValues})}
            style={[styles.filterInput, styles.filterRangeInput]}
          />
        </View>
      );
    }
    return null;
  }

  function renderItem({item}: {item: SourceItem}) {
    const key = sourceIdFromSourceItem(item);
    const selected = selectedIds.has(key);
    const pageLabel =
      item.kind === 'tankoubon'
        ? t('source.archives', {count: item.children?.length || 0})
        : t('source.pages', {count: item.page_count || 0});
    return (
      <View style={styles.card}>
        <TouchableOpacity
          accessibilityRole="button"
          accessibilityLabel={item.title || item.remote_id}
          activeOpacity={0.82}
          onPress={() => openItem(item)}>
          <View style={styles.coverWrap}>
            {item.cover ? (
              <FastImage
                source={{uri: item.cover}}
                resizeMode={FastImage.resizeMode.cover}
                style={styles.cover}
              />
            ) : (
              <View style={styles.coverPlaceholder}>
                <Text style={styles.coverPlaceholderText}>{t('common.noCover')}</Text>
              </View>
            )}
            {item.kind === 'tankoubon' ? (
              <View style={styles.badge}>
                <Text style={styles.badgeText}>{t('source.tankoubon')}</Text>
              </View>
            ) : null}
            {selectionMode ? (
              <View style={[styles.cardAction, selected && styles.cardActionSelected]}>
                {selected ? (
                  <Check color={colors.white} size={16} />
                ) : (
                  <Square color={colors.white} size={14} />
                )}
              </View>
            ) : null}
          </View>
          <View style={styles.cardBody}>
            <Text numberOfLines={2} style={styles.cardTitle}>
              {item.title || item.remote_id}
            </Text>
            <Text numberOfLines={1} style={styles.cardMeta}>
              {pageLabel}
              {item.subtitle ? ` · ${item.subtitle}` : ''}
            </Text>
            {item.tags && item.tags.length > 0 ? (
              <Text numberOfLines={1} style={styles.cardTags}>
                {item.tags.slice(0, 3).join(', ')}
              </Text>
            ) : null}
          </View>
        </TouchableOpacity>
        {!selectionMode ? (
          <TouchableOpacity
            accessibilityRole="button"
            accessibilityLabel={`${t('source.addToCategory')} ${item.title || item.remote_id}`}
            onPress={() => openCategoryDialogForItems([item])}
            style={styles.cardAction}>
            <FolderPlus color={colors.white} size={16} />
          </TouchableOpacity>
        ) : null}
      </View>
    );
  }

  const enabledPlugins = plugins;
  const dialogTarget = libraryDialogItems[0];
  const dialogDescription =
    libraryDialogItems.length > 1
      ? t('source.addDescriptionMulti', {count: libraryDialogItems.length})
      : dialogTarget
        ? t('source.addDescription', {title: dialogTarget.title || dialogTarget.remote_id})
        : '';

  return (
    <View style={{backgroundColor: colors.background, flex: 1}}>
      <FlatList
        data={items}
        keyExtractor={sourceIdFromSourceItem}
        numColumns={2}
        columnWrapperStyle={styles.grid}
        contentContainerStyle={{
          paddingTop: insets.top + spacing.lg,
          paddingHorizontal: spacing.lg,
          paddingBottom: 120,
        }}
        ListHeaderComponent={
          <View style={styles.sectionGap}>
            <View style={styles.header}>
              <TouchableOpacity
                accessibilityRole="button"
                accessibilityLabel={t('common.back')}
                onPress={() => navigation.goBack()}
                style={styles.backButton}>
                <ArrowLeft color={colors.text} size={22} />
              </TouchableOpacity>
              <View style={styles.titleBlock}>
                <Text style={styles.title}>{t('source.title')}</Text>
                <Text style={styles.subtitle}>{t('source.subtitle')}</Text>
              </View>
              <View style={styles.headerActions}>
                {hasSearched && items.length > 0 ? (
                  selectionMode ? (
                    <TouchableOpacity
                      accessibilityRole="button"
                      accessibilityLabel={t('source.cancel')}
                      onPress={exitSelectionMode}
                      style={styles.smallButton}>
                      <X color={colors.text} size={14} />
                      <Text style={styles.smallButtonText}>{t('source.cancel')}</Text>
                    </TouchableOpacity>
                  ) : (
                    <TouchableOpacity
                      accessibilityRole="button"
                      accessibilityLabel={t('source.multiSelect')}
                      onPress={enterSelectionMode}
                      style={styles.smallButton}>
                      <Text style={styles.smallButtonText}>{t('source.multiSelect')}</Text>
                    </TouchableOpacity>
                  )
                ) : null}
                {hasSearched ? (
                  <TouchableOpacity
                    accessibilityRole="button"
                    accessibilityLabel={t('source.refresh')}
                    disabled={loadingItems}
                    onPress={refresh}
                    style={[styles.smallButton, loadingItems && styles.disabled]}>
                    <RefreshCw color={colors.text} size={14} />
                  </TouchableOpacity>
                ) : null}
              </View>
            </View>

            {loadingPlugins ? (
              <Text style={styles.subtitle}>{t('source.loadingPlugins')}</Text>
            ) : enabledPlugins.length > 0 ? (
              <ScrollView horizontal showsHorizontalScrollIndicator={false}>
                <View style={styles.chipsRow}>
                  {enabledPlugins.map(plugin => {
                    const active = plugin.namespace === selectedPlugin;
                    return (
                      <TouchableOpacity
                        key={plugin.namespace}
                        accessibilityRole="button"
                        accessibilityLabel={plugin.name || plugin.namespace}
                        onPress={() => setSelectedPlugin(plugin.namespace)}
                        style={[styles.chip, active && styles.chipActive]}>
                        <Text style={[styles.chipText, active && styles.chipTextActive]}>
                          {plugin.name || plugin.namespace}
                        </Text>
                      </TouchableOpacity>
                    );
                  })}
                </View>
              </ScrollView>
            ) : null}

            <View style={styles.searchRow}>
              <TextInput
                accessibilityLabel={t('source.searchPlaceholder')}
                placeholder={t('source.searchPlaceholder')}
                placeholderTextColor={colors.textMuted}
                value={searchQuery}
                onChangeText={setSearchQuery}
                onSubmitEditing={() => handleSearch(1)}
                returnKeyType="search"
                style={styles.searchInput}
              />
              <TouchableOpacity
                accessibilityRole="button"
                accessibilityLabel={t('source.search')}
                disabled={loadingItems || !selectedPlugin}
                onPress={() => handleSearch(1)}
                style={[styles.searchButton, (loadingItems || !selectedPlugin) && styles.disabled]}>
                <Search color={colors.white} size={16} />
                <Text style={styles.searchButtonText}>{t('source.search')}</Text>
              </TouchableOpacity>
            </View>

            {filterSchema.length > 0 ? (
              <ScrollView horizontal showsHorizontalScrollIndicator={false}>
                <View style={styles.chipsRow}>
                  {filterSchema.map(renderFilter)}
                </View>
              </ScrollView>
            ) : null}
          </View>
        }
        ListEmptyComponent={
          loadingItems || loadingPlugins ? (
            <View style={styles.empty}>
              <ActivityIndicator color={colors.primary} size="large" />
            </View>
          ) : pluginsError ? (
            <View style={styles.empty}>
              <Globe color={colors.textMuted} size={40} />
              <Text style={styles.emptyTitle}>{t('source.loadPluginsFailed')}</Text>
              <Text style={styles.emptyText}>{pluginsError}</Text>
            </View>
          ) : enabledPlugins.length === 0 ? (
            <View style={styles.empty}>
              <Globe color={colors.textMuted} size={40} />
              <Text style={styles.emptyTitle}>{t('source.empty')}</Text>
              <Text style={styles.emptyText}>{t('source.noPlugins')}</Text>
            </View>
          ) : browseError ? (
            <View style={styles.empty}>
              <Globe color={colors.textMuted} size={40} />
              <Text style={styles.emptyTitle}>{t('source.loadFailed')}</Text>
              <Text style={styles.emptyText}>{browseError}</Text>
              <TouchableOpacity
                accessibilityRole="button"
                accessibilityLabel={t('source.retry')}
                onPress={refresh}
                style={[styles.smallButton, styles.smallButtonPrimary]}>
                <Text style={[styles.smallButtonText, styles.smallButtonTextPrimary]}>
                  {t('source.retry')}
                </Text>
              </TouchableOpacity>
            </View>
          ) : (
            <View style={styles.empty}>
              <Globe color={colors.textMuted} size={40} />
              <Text style={styles.emptyText}>
                {hasSearched ? t('source.noResults') : t('source.selectPluginHint')}
              </Text>
            </View>
          )
        }
        ListFooterComponent={
          items.length > 0 ? (
            <View style={styles.pagination}>
              <TouchableOpacity
                accessibilityRole="button"
                accessibilityLabel={t('source.prevPage')}
                disabled={currentPage <= 1 || loadingItems}
                onPress={() => changePage(currentPage - 1)}
                style={[
                  styles.pageButton,
                  (currentPage <= 1 || loadingItems) && styles.pageButtonDisabled,
                ]}>
                <ChevronLeft color={colors.text} size={16} />
                <Text style={styles.pageButtonText}>{t('source.prevPage')}</Text>
              </TouchableOpacity>
              <Text style={styles.pageText}>{t('source.page', {page: currentPage})}</Text>
              <TouchableOpacity
                accessibilityRole="button"
                accessibilityLabel={t('source.nextPage')}
                disabled={!hasNextPage || loadingItems}
                onPress={() => changePage(currentPage + 1)}
                style={[
                  styles.pageButton,
                  (!hasNextPage || loadingItems) && styles.pageButtonDisabled,
                ]}>
                <Text style={styles.pageButtonText}>{t('source.nextPage')}</Text>
                <ChevronRight color={colors.text} size={16} />
              </TouchableOpacity>
            </View>
          ) : undefined
        }
        renderItem={renderItem}
        showsVerticalScrollIndicator={false}
      />

      {selectionMode ? (
        <View style={[styles.selectionBarWrap, {paddingBottom: Math.max(insets.bottom, spacing.md)}]}>
          <View style={styles.selectionBar}>
            <Text style={styles.selectionCount}>
              {t('source.selectedCount', {count: selectedIds.size})}
            </Text>
            <TouchableOpacity
              accessibilityRole="button"
              accessibilityLabel={t('source.selectAll')}
              onPress={selectAll}
              style={styles.selectionButton}>
              <Text style={styles.selectionButtonText}>{t('source.selectAll')}</Text>
            </TouchableOpacity>
            <TouchableOpacity
              accessibilityRole="button"
              accessibilityLabel={t('source.addToCategory')}
              disabled={selectedItems.length === 0 || librarySubmitting}
              onPress={() => openCategoryDialogForItems(selectedItems)}
              style={[
                styles.selectionButton,
                (selectedItems.length === 0 || librarySubmitting) && styles.disabled,
              ]}>
              <FolderPlus color={colors.primary} size={14} />
              <Text style={styles.selectionButtonPrimaryText}>{t('source.addToCategory')}</Text>
            </TouchableOpacity>
          </View>
        </View>
      ) : null}

      <CategoryPickerModal
        visible={libraryDialogOpen}
        title={
          libraryDialogItems.length > 1 ? t('source.batchAddTitle') : t('source.addTitle')
        }
        description={dialogDescription}
        confirmLabel={t('source.confirmAdd')}
        initialCategoryId={libraryDialogCategoryId}
        loading={librarySubmitting}
        onClose={() => setLibraryDialogOpen(false)}
        onConfirm={handleConfirmAdd}
      />
    </View>
  );
}
