import React, {useMemo} from 'react';
import {StyleSheet, TouchableOpacity} from 'react-native';
import {useSafeAreaInsets} from 'react-native-safe-area-context';
import {Sparkles} from 'lucide-react-native';

import {useAssistant} from '../../assistant/AssistantContext';
import {useI18n} from '../../i18n';
import {useTheme} from '../../theme/ThemeContext';

export function AssistantFab() {
  const assistant = useAssistant();
  const {t} = useI18n();
  const {colors} = useTheme();
  const insets = useSafeAreaInsets();

  const styles = useMemo(
    () =>
      StyleSheet.create({
        fab: {
          alignItems: 'center',
          backgroundColor: colors.primary,
          borderRadius: 28,
          bottom: insets.bottom + 76,
          elevation: 8,
          height: 56,
          justifyContent: 'center',
          position: 'absolute',
          right: 16,
          shadowColor: '#000',
          shadowOffset: {width: 0, height: 4},
          shadowOpacity: 0.22,
          shadowRadius: 10,
          width: 56,
          zIndex: 60,
        },
      }),
    [colors.primary, insets.bottom],
  );

  if (!assistant.available || assistant.open) return null;

  return (
    <TouchableOpacity
      accessibilityRole="button"
      accessibilityLabel={t('assistant.open')}
      activeOpacity={0.82}
      onPress={assistant.openPanel}
      style={styles.fab}>
      <Sparkles color={colors.white} size={24} />
    </TouchableOpacity>
  );
}
