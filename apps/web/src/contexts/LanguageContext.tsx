import { createContext, createSignal, createTrackedEffect, useContext, type ParentComponent } from 'solid-js';
import zhMessages from '../../messages/zh.json';
import enMessages from '../../messages/en.json';

type Language = 'zh' | 'en';
type TranslationParams = Record<string, string | number | boolean | null | undefined>;
type TranslationMessages = { [key: string]: string | TranslationMessages };

interface LanguageContextType {
  language: Language;
  setLanguage: (lang: Language) => void;
  t: (key: string, params?: TranslationParams) => string;
  messages: TranslationMessages;
}

const messages: Record<Language, TranslationMessages> = {
  zh: zhMessages as TranslationMessages,
  en: enMessages as TranslationMessages,
};

const LanguageContext = createContext<LanguageContextType | undefined>(undefined);

function resolveMessage(source: TranslationMessages, key: string): string | null {
  const keys = key.split('.');
  let current: string | TranslationMessages = source;
  for (const segment of keys) {
    if (typeof current === 'string') return null;
    const next: string | TranslationMessages | undefined = current[segment];
    if (next === undefined) return null;
    current = next;
  }
  return typeof current === 'string' ? current : null;
}

function interpolateMessage(template: string, params?: TranslationParams): string {
  if (!params) return template;
  let result = template;
  Object.keys(params).forEach((param) => {
    result = result.replace(new RegExp('\\{' + param + '\\}', 'g'), String(params[param]));
  });
  return result;
}

function resolveInitialLanguage(): Language {
  if (typeof window === 'undefined') return 'zh';
  const savedLanguage = window.localStorage.getItem('language');
  if (savedLanguage === 'zh' || savedLanguage === 'en') return savedLanguage;
  return window.navigator.language.toLowerCase().startsWith('en') ? 'en' : 'zh';
}

export const LanguageProvider: ParentComponent = (props) => {
  const [language, setLanguage] = createSignal<Language>(resolveInitialLanguage());

  createTrackedEffect(() => {
    const lang = language();
    if (typeof window === 'undefined') return;
    localStorage.setItem('language', lang);
    document.documentElement.lang = lang;
    window.dispatchEvent(new CustomEvent('languagechange', { detail: lang }));
  });

  const t = (key: string, params?: TranslationParams): string => {
    const value = resolveMessage(messages[language()], key) ?? resolveMessage(messages.zh, key) ?? key;
    return interpolateMessage(value, params);
  };

  const value: LanguageContextType = {
    get language() {
      return language();
    },
    setLanguage,
    t,
    get messages() {
      return messages[language()];
    },
  };

  return <LanguageContext value={value}>{props.children}</LanguageContext>;
};

export function useLanguage() {
  const context = useContext(LanguageContext);
  if (context === undefined) {
    throw new Error('useLanguage must be used within a LanguageProvider');
  }
  return context;
}
