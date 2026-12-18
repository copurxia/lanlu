import { createSignal, createTrackedEffect, onSettled, Show } from 'solid-js';
import { useNavigate, useLocation } from '@solidjs/router';
import { Button } from '@/components/ui/button';
import { Input } from '@/components/ui/input';
import { Label } from '@/components/ui/label';
import { Tabs, TabsContent, TabsList, TabsTrigger } from '@/components/ui/tabs';
import { Card, CardContent } from '@/components/ui/card';
import { LogIn, ShieldCheck, Key } from '@lucide/solid';
import { Avatar, AvatarFallback, AvatarImage } from '@/components/ui/avatar';
import { useAuth } from '@/contexts/AuthContext';
import { useLanguage } from '@/contexts/LanguageContext';
import { useServerInfo } from '@/contexts/ServerInfoContext';
import { AuthService } from '@/lib/services/auth-service';
import { TotpAuthService } from '@/lib/services/totp-auth-service';
import { WebauthnAuthService } from '@/lib/services/webauthn-auth-service';
import { LanguageButton } from '@/components/language/LanguageButton';
import { ThemeButton } from '@/components/theme/theme-toggle';
import { Logo } from '@/components/brand/Logo';
import type { AuthLoginPendingTotp } from '@/types/auth';
import { extractApiError } from '@/lib/utils/api-utils';

type LoginMode = 'account' | 'passkey';

function LoginForm() {
  const { t } = useLanguage();
  const serverCtx = useServerInfo();
  const auth = useAuth();
  const navigate = useNavigate();
  const location = useLocation();
  const searchParams = () => new URLSearchParams(location.search);
  const redirectTo = () => searchParams().get('redirect') || '/';

  const LOGIN_USERNAME_STORAGE_KEY = 'lanlu.login.username';

  const [mode, setMode] = createSignal<LoginMode>('account');
  const [username, setUsername] = createSignal(
    (() => {
      if (typeof window === 'undefined') return '';
      try {
        return window.localStorage.getItem(LOGIN_USERNAME_STORAGE_KEY) || '';
      } catch {
        return '';
      }
    })()
  );
  const [password, setPassword] = createSignal('');
  const [totpChallengeId, setTotpChallengeId] = createSignal('');
  const [totpCode, setTotpCode] = createSignal('');
  const [recoveryCode, setRecoveryCode] = createSignal('');
  const [totpMethod, setTotpMethod] = createSignal<'totp' | 'recovery_code'>('totp');
  const [passkeySupported, setPasskeySupported] = createSignal(false);
  const [error, setError] = createSignal<string | null>(null);
  const [isLoading, setIsLoading] = createSignal(false);
  // 登录头像预取：输完用户名（防抖 400ms）后从免登录接口加载头像，
  // 用户不存在/未设头像时接口 404，Avatar 自动回退到首字母占位。
  const [avatarName, setAvatarName] = createSignal('');

  // 如果已登录，重定向到首页或指定页面
  createTrackedEffect(() => {
    if (auth.isAuthenticated) {
      navigate(redirectTo());
    }
  });

  // 用户名防抖 → 头像预取（含刷新后恢复的上次登录用户名）
  createTrackedEffect(() => {
    const trimmed = username().trim();
    if (!trimmed) {
      setAvatarName('');
      return;
    }
    const timer = window.setTimeout(() => setAvatarName(trimmed), 400);
    return () => window.clearTimeout(timer);
  });

  const avatarSrc = () => (avatarName() ? `/api/auth/avatar/${encodeURIComponent(avatarName())}` : '');
  const avatarInitial = () => avatarName().charAt(0).toUpperCase();

  onSettled(() => {
    setPasskeySupported(WebauthnAuthService.isSupported());
  });

  const isPendingTotp = (data: unknown): data is AuthLoginPendingTotp => {
    if (!data || typeof data !== 'object') return false;
    return (data as AuthLoginPendingTotp).requiresTotp === true;
  };

  const handleAccountLogin = async () => {
    const currentUsername = username();
    const currentPassword = password();
    if (!currentUsername.trim() || !currentPassword) return;
    setIsLoading(true);
    setError(null);
    try {
      const resp = await AuthService.login({
        username: currentUsername.trim(),
        password: currentPassword,
        tokenName: 'web',
      });
      if (isPendingTotp(resp.data)) {
        setTotpChallengeId(resp.data.challengeId);
        setTotpCode('');
        setRecoveryCode('');
        setTotpMethod('totp');
        setPassword('');
        return;
      }
      try {
        window.localStorage.removeItem(LOGIN_USERNAME_STORAGE_KEY);
      } catch {
        // Ignore.
      }
      auth.login(null, resp.data.user);
    } catch (e) {
      try {
        window.localStorage.setItem(LOGIN_USERNAME_STORAGE_KEY, currentUsername.trim());
      } catch {
        // Ignore.
      }
      setError(extractApiError(e, 'Login failed'));
    } finally {
      setIsLoading(false);
    }
  };

  const handleTotpVerify = async () => {
    const challengeId = totpChallengeId();
    const method = totpMethod();
    const code = totpCode();
    const recovery = recoveryCode();
    if (!challengeId.trim()) return;
    if (method === 'totp' && !code.trim()) return;
    if (method === 'recovery_code' && !recovery.trim()) return;

    setIsLoading(true);
    setError(null);
    try {
      const resp = await TotpAuthService.verifyLogin({
        challengeId: challengeId.trim(),
        code: method === 'totp' ? code.trim() : '',
        recoveryCode: method === 'recovery_code' ? recovery.trim() : '',
      });
      try {
        window.localStorage.removeItem(LOGIN_USERNAME_STORAGE_KEY);
      } catch {
        // Ignore.
      }
      setTotpChallengeId('');
      setTotpCode('');
      setRecoveryCode('');
      auth.login(null, resp.data.user);
    } catch (e) {
      setError(extractApiError(e, t('auth.totpVerifyFailed')));
    } finally {
      setIsLoading(false);
    }
  };

  const handlePasskeyLogin = async () => {
    setIsLoading(true);
    setError(null);
    try {
      const resp = await WebauthnAuthService.loginWithPasskey();
      try {
        window.localStorage.removeItem(LOGIN_USERNAME_STORAGE_KEY);
      } catch {
        // Ignore.
      }
      auth.login(null, resp.data.user);
    } catch (e) {
      try {
        if (username().trim()) {
          window.localStorage.setItem(LOGIN_USERNAME_STORAGE_KEY, username().trim());
        }
      } catch {
        // Ignore.
      }
      setError(extractApiError(e, t('auth.passkeyLoginFailed')));
    } finally {
      setIsLoading(false);
    }
  };

  const handleModeChange = (value: string) => {
    if (value === 'account' || value === 'passkey') {
      setMode(value);
    }
  };

  const handleKeyPress = (e: KeyboardEvent) => {
    if (e.key !== 'Enter') return;
    if (mode() === 'account') {
      if (totpChallengeId()) void handleTotpVerify();
      else void handleAccountLogin();
    }
    else void handlePasskeyLogin();
  };

  return (
    <Show
      when={!auth.isAuthenticated}
      fallback={
        <div class="flex items-center justify-center min-h-screen bg-background">
          <div class="text-center">
            <div class="animate-spin rounded-full h-8 w-8 border-b-2 border-primary mx-auto"></div>
            <p class="mt-2 text-sm text-muted-foreground">{t('common.loading')}</p>
          </div>
        </div>
      }
    >
      <div class="min-h-screen grid lg:grid-cols-2">
        {/* Left Side: Visual/Branding (Hidden on mobile) */}
        <div class="hidden lg:flex flex-col justify-between p-12 bg-muted relative overflow-hidden">
          <div class="absolute inset-0 bg-linear-to-br from-primary/20 via-background to-background z-0" />
          <div class="absolute inset-0 bg-[url('https://images.unsplash.com/photo-1578632738908-4521c726eebf?q=80&w=2070&auto=format&fit=crop')] bg-cover bg-center opacity-10 grayscale z-[-1]" />

          <div class="relative z-10 flex items-center gap-2 text-2xl font-bold tracking-tight">
            <Logo width={40} height={40} />
            <span>{serverCtx.serverName}</span>
          </div>

          <div class="relative z-10 space-y-6">
            <blockquote class="space-y-2">
              <p class="text-3xl font-medium leading-tight">
                {t('home.description')}
              </p>
              <footer class="text-lg text-muted-foreground">
                {t('login.description')}
              </footer>
            </blockquote>
          </div>

          <div class="relative z-10 text-sm text-muted-foreground">
            © 2025 {serverCtx.serverName}. All rights reserved.
          </div>
        </div>

        {/* Right Side: Login Form */}
        <div class="flex items-center justify-center p-8 bg-background relative">
          {/* Align with left panel padding on desktop */}
          <div class="absolute top-4 right-4 lg:top-12 lg:right-12 flex items-center gap-2">
            <LanguageButton />
            <ThemeButton />
          </div>

          <div class="w-full max-w-[400px] space-y-6 animate-slide-in-from-bottom">
            <div class="lg:hidden flex flex-col items-center space-y-2 mb-8">
              <Logo width={64} height={64} class="rounded-lg shadow-lg" />
              <h1 class="text-2xl font-bold">{serverCtx.serverName}</h1>
            </div>

            {/* Match CardContent padding on desktop so the header aligns with form fields */}
            <div class="hidden lg:block space-y-2 text-center lg:text-left lg:px-6">
              <h2 class="text-3xl font-bold tracking-tight">{t('auth.login')}</h2>
              <p class="text-muted-foreground">
                {t('auth.loginDescription')}
              </p>
            </div>

            {/* Mobile: avoid the "card" backdrop (looks like an extra wrapper in dark mode). */}
            <Card class="border-none shadow-none bg-transparent lg:bg-card lg:border lg:shadow-xs">
              <CardContent class="pt-6 px-0 lg:px-6">
                <Tabs value={mode()} onValueChange={handleModeChange} class="w-full">
                  <TabsList class={`grid w-full mb-8 ${passkeySupported() ? 'grid-cols-2' : 'grid-cols-1'}`}>
                    <TabsTrigger value="account" class="flex items-center gap-2">
                      <ShieldCheck class="h-4 w-4" />
                      {t('auth.accountLogin')}
                    </TabsTrigger>
                    {passkeySupported() ? (
                      <TabsTrigger value="passkey" class="flex items-center gap-2">
                        <Key class="h-4 w-4" />
                        {t('auth.passkeyLogin')}
                      </TabsTrigger>
                    ) : null}
                  </TabsList>

                  <TabsContent value="account" class="space-y-4">
                    {totpChallengeId() ? (
                      <>
                        <p class="text-sm text-muted-foreground">{t('auth.totpRequiredDescription')}</p>
                        <Tabs value={totpMethod()} onValueChange={(value: string) => setTotpMethod(value as 'totp' | 'recovery_code')}>
                          <TabsList class="grid w-full grid-cols-2">
                            <TabsTrigger value="totp">{t('auth.totpCode')}</TabsTrigger>
                            <TabsTrigger value="recovery_code">{t('auth.recoveryCode')}</TabsTrigger>
                          </TabsList>
                          <TabsContent value="totp" class="space-y-2">
                            <Label for="totpCode">{t('auth.totpCode')}</Label>
                            <Input
                              id="totpCode"
                              name="totp"
                              type="text"
                              value={totpCode()}
                              onChange={(e: any) => setTotpCode(e.target.value)}
                              onKeyDown={handleKeyPress}
                              placeholder={t('auth.totpCodePlaceholder')}
                              disabled={isLoading()}
                              inputMode="numeric"
                              autoComplete="one-time-code"
                              autoCapitalize="none"
                              autoCorrect="off"
                              class="h-11"
                            />
                          </TabsContent>
                          <TabsContent value="recovery_code" class="space-y-2">
                            <Label for="recoveryCode">{t('auth.recoveryCode')}</Label>
                            <Input
                              id="recoveryCode"
                              name="recovery_code"
                              type="text"
                              value={recoveryCode()}
                              onChange={(e: any) => setRecoveryCode(e.target.value)}
                              onKeyDown={handleKeyPress}
                              placeholder={t('auth.recoveryCodePlaceholder')}
                              disabled={isLoading()}
                              autoComplete="off"
                              autoCapitalize="none"
                              autoCorrect="off"
                              class="h-11"
                            />
                          </TabsContent>
                        </Tabs>
                      </>
                    ) : (
                      <>
                        <div class="flex justify-center pb-2">
                          <Avatar class="h-16 w-16">
                            <AvatarImage src={avatarSrc()} alt={avatarName()} />
                            <AvatarFallback class="text-lg">
                              {avatarInitial() || <Key class="h-6 w-6 text-muted-foreground" />}
                            </AvatarFallback>
                          </Avatar>
                        </div>
                        <div class="space-y-2">
                          <Label for="username">{t('auth.username')}</Label>
                          <Input
                            id="username"
                            value={username()}
                            onChange={(e: any) => setUsername(e.target.value)}
                            onKeyDown={handleKeyPress}
                            placeholder={t('auth.usernamePlaceholder')}
                            disabled={isLoading()}
                            autoComplete="username"
                            class="h-11"
                          />
                        </div>
                        <div class="space-y-2">
                          <Label for="password">{t('auth.password')}</Label>
                          <Input
                            id="password"
                            type="password"
                            value={password()}
                            onChange={(e: any) => setPassword(e.target.value)}
                            onKeyDown={handleKeyPress}
                            placeholder={t('auth.passwordPlaceholder')}
                            disabled={isLoading()}
                            autoComplete="current-password"
                            class="h-11"
                          />
                        </div>
                      </>
                    )}
                  </TabsContent>

                  <TabsContent value="passkey" class="space-y-4">
                    <p class="text-sm text-muted-foreground">{t('auth.passkeyLoginDescription')}</p>
                  </TabsContent>
                </Tabs>

                {error() && (
                  <div class="mt-4 p-3 text-sm text-destructive bg-destructive/10 rounded-md border border-destructive/20 animate-shake">
                    {error()}
                  </div>
                )}

                {totpChallengeId() ? (
                  <div class="mt-6 grid grid-cols-2 gap-3">
                    <Button
                      type="button"
                      variant="outline"
                      class="h-11 w-full"
                      disabled={isLoading()}
                      onClick={() => setTotpChallengeId('')}
                    >
                      {t('common.back')}
                    </Button>
                    <Button
                      type="button"
                      class="h-11 w-full text-base font-medium transition-all active:scale-[0.98]"
                      onClick={handleTotpVerify}
                      disabled={isLoading() || (totpMethod() === 'totp' ? !totpCode().trim() : !recoveryCode().trim())}
                    >
                      {isLoading() ? (
                        <div class="flex items-center gap-2">
                          <div class="h-4 w-4 animate-spin rounded-full border-2 border-current border-t-transparent" />
                          {t('auth.verifyingTotp')}
                        </div>
                      ) : (
                        <div class="flex items-center gap-2">
                          <LogIn class="h-4 w-4" />
                          {t('auth.verifyTotp')}
                        </div>
                      )}
                    </Button>
                  </div>
                ) : (
                  <Button
                    type="button"
                    class="w-full mt-6 h-11 text-base font-medium transition-all active:scale-[0.98]"
                    onClick={mode() === 'account' ? handleAccountLogin : handlePasskeyLogin}
                    disabled={isLoading() || (mode() === 'account' ? (!username().trim() || !password()) : false)}
                  >
                    {isLoading() ? (
                      <div class="flex items-center gap-2">
                        <div class="h-4 w-4 animate-spin rounded-full border-2 border-current border-t-transparent" />
                        {t('auth.loggingIn')}
                      </div>
                    ) : (
                      <div class="flex items-center gap-2">
                        <LogIn class="h-4 w-4" />
                        {t('auth.login')}
                      </div>
                    )}
                  </Button>
                )}
              </CardContent>
            </Card>

            <div class="text-center text-sm text-muted-foreground lg:hidden">
              © 2025 {serverCtx.serverName}. All rights reserved.
            </div>
          </div>
        </div>
      </div>
    </Show>
  );
}

export default function LoginPage() {
  return <LoginForm />;
}
