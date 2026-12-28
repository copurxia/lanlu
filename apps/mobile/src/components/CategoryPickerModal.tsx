import React, {useEffect, useMemo, useState} from 'react';
import {
  ActivityIndicator,
  Modal,
  ScrollView,
  StyleSheet,
  Text,
  TouchableOpacity,
  View,
} from 'react-native';
import {Check} from 'lucide-react-native';

import {fetchCategoriesShared} from '../api/catalog';
import {useI18n} from '../i18n';
import {spacing, radius} from '../theme/colors';
import {useTheme} from '../theme/ThemeContext';
import type {Category} from '../types/api';

type Props = {
  visible: boolean;
  title?: string;
  description?: string;
  confirmLabel?: string;
  initialCategoryId?: number;
  loading?: boolean;
  onClose: () => void;
  onConfirm: (categoryId: number) => void | Promise<void>;
};

export function CategoryPickerModal({
  visible,
  title,
  description,
  confirmLabel,
  initialCategoryId,
  loading = false,
  onClose,
  onConfirm,
}: Props) {
  const {t} = useI18n();
  const {colors} = useTheme();
  const [categories, setCategories] = useState<Category[]>([]);
  const [selectedCategory, setSelectedCategory] = useState('');
  const [loadingCategories, setLoadingCategories] = useState(false);

  const styles = useMemo(
    () =>
      StyleSheet.create({
        backdrop: {
          backgroundColor: 'rgba(0,0,0,0.45)',
          flex: 1,
          justifyContent: 'center',
          padding: spacing.lg,
        },
        card: {
          backgroundColor: colors.surface,
          borderColor: colors.border,
          borderRadius: radius.md,
          borderWidth: StyleSheet.hairlineWidth,
          maxHeight: '80%',
          padding: spacing.lg,
        },
        title: {color: colors.text, fontSize: 18, fontWeight: '800'},
        description: {color: colors.textMuted, fontSize: 13, marginTop: spacing.xs},
        sectionLabel: {
          color: colors.textMuted,
          fontSize: 12,
          fontWeight: '700',
          marginBottom: spacing.xs,
          marginTop: spacing.md,
          textTransform: 'uppercase',
        },
        list: {maxHeight: 280},
        row: {
          alignItems: 'center',
          borderBottomColor: colors.border,
          borderBottomWidth: StyleSheet.hairlineWidth,
          flexDirection: 'row',
          gap: spacing.sm,
          paddingVertical: spacing.md,
        },
        rowText: {color: colors.text, flex: 1, fontSize: 15, fontWeight: '600'},
        rowTextSelected: {color: colors.primary},
        check: {
          alignItems: 'center',
          borderColor: colors.borderStrong,
          borderRadius: 10,
          borderWidth: StyleSheet.hairlineWidth,
          height: 20,
          justifyContent: 'center',
          width: 20,
        },
        checkSelected: {backgroundColor: colors.primary, borderColor: colors.primary},
        empty: {
          color: colors.textMuted,
          fontSize: 13,
          paddingVertical: spacing.lg,
          textAlign: 'center',
        },
        actions: {
          flexDirection: 'row',
          gap: spacing.sm,
          justifyContent: 'flex-end',
          marginTop: spacing.lg,
        },
        button: {
          borderRadius: radius.md,
          paddingHorizontal: spacing.lg,
          paddingVertical: spacing.sm,
        },
        buttonCancel: {backgroundColor: colors.surfaceMuted},
        buttonConfirm: {backgroundColor: colors.primary},
        buttonText: {color: colors.text, fontSize: 14, fontWeight: '700'},
        buttonTextConfirm: {color: colors.white, fontSize: 14, fontWeight: '700'},
        disabled: {opacity: 0.5},
      }),
    [colors],
  );

  useEffect(() => {
    if (!visible) return;
    let cancelled = false;
    setLoadingCategories(true);
    setCategories([]);
    setSelectedCategory('');
    fetchCategoriesShared()
      .then(cats => {
        if (cancelled) return;
        const enabled = cats.filter(category => category.enabled !== false);
        setCategories(enabled);
        if (initialCategoryId && enabled.some(category => category.id === initialCategoryId)) {
          setSelectedCategory(String(initialCategoryId));
        } else if (enabled.length === 1) {
          setSelectedCategory(String(enabled[0].id));
        }
      })
      .catch(() => undefined)
      .finally(() => {
        if (!cancelled) setLoadingCategories(false);
      });
    return () => {
      cancelled = true;
    };
  }, [visible, initialCategoryId]);

  function handleConfirm() {
    const value = selectedCategory;
    if (!value || loading) return;
    const categoryId = Number(value);
    if (!Number.isFinite(categoryId) || categoryId <= 0) return;
    onConfirm(categoryId);
  }

  return (
    <Modal animationType="fade" onRequestClose={onClose} transparent visible={visible}>
      <View style={styles.backdrop}>
        <View style={styles.card}>
          <Text style={styles.title}>{title || t('source.addTitle')}</Text>
          {description ? <Text style={styles.description}>{description}</Text> : null}
          <Text style={styles.sectionLabel}>{t('source.selectCategory')}</Text>
          {loadingCategories ? (
            <View style={styles.empty}>
              <ActivityIndicator color={colors.primary} />
              <Text style={styles.empty}>{t('source.loadingCategories')}</Text>
            </View>
          ) : categories.length === 0 ? (
            <Text style={styles.empty}>{t('source.noCategories')}</Text>
          ) : (
            <ScrollView style={styles.list}>
              {categories.map(category => {
                const value = String(category.id);
                const selected = selectedCategory === value;
                return (
                  <TouchableOpacity
                    key={category.catid || value}
                    accessibilityRole="button"
                    accessibilityLabel={category.name}
                    accessibilityState={{selected}}
                    onPress={() => setSelectedCategory(value)}
                    style={styles.row}>
                    <Text style={[styles.rowText, selected && styles.rowTextSelected]}>
                      {category.icon ? `${category.icon} ` : ''}
                      {category.name}
                    </Text>
                    <View style={[styles.check, selected && styles.checkSelected]}>
                      {selected ? <Check color={colors.white} size={13} /> : null}
                    </View>
                  </TouchableOpacity>
                );
              })}
            </ScrollView>
          )}
          <View style={styles.actions}>
            <TouchableOpacity
              accessibilityRole="button"
              accessibilityLabel={t('common.cancel')}
              disabled={loading}
              onPress={onClose}
              style={[styles.button, styles.buttonCancel, loading && styles.disabled]}>
              <Text style={styles.buttonText}>{t('common.cancel')}</Text>
            </TouchableOpacity>
            <TouchableOpacity
              accessibilityRole="button"
              accessibilityLabel={confirmLabel || t('source.confirmAdd')}
              disabled={loading || loadingCategories || !selectedCategory}
              onPress={handleConfirm}
              style={[
                styles.button,
                styles.buttonConfirm,
                (loading || loadingCategories || !selectedCategory) && styles.disabled,
              ]}>
              <Text style={styles.buttonTextConfirm}>
                {loading ? t('common.saving') : confirmLabel || t('source.confirmAdd')}
              </Text>
            </TouchableOpacity>
          </View>
        </View>
      </View>
    </Modal>
  );
}
