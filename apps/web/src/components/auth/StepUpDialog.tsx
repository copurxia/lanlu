import { createEffect, createSignal } from 'solid-js';
import { Dialog, DialogBody, DialogContent, DialogFooter, DialogHeader, DialogTitle } from '@/components/ui/dialog';
import { Button } from '@/components/ui/button';
import { Input } from '@/components/ui/input';
import { Label } from '@/components/ui/label';
import { StepUpAuthService, type StepUpOptions } from '@/lib/services/step-up-auth-service';
import { WebauthnAuthService } from '@/lib/services/webauthn-auth-service';
import { extractApiError } from '@/lib/utils/api-utils';

type StepUpMethod = 'password' | 'totp' | 'passkey';

interface StepUpDialogProps {
  open: boolean;
  purpose?: string;
  onOpenChange: (open: boolean) => void;
  onVerified: () => void;
}

export function StepUpDialog(props: StepUpDialogProps) {
  const [loading, setLoading] = createSignal(false);
  const [options, setOptions] = createSignal<StepUpOptions | null>(null);
  const [error, setError] = createSignal<string | null>(null);
  const [method, setMethod] = createSignal<StepUpMethod>('password');
  const [password, setPassword] = createSignal('');
  const [totpCode, setTotpCode] = createSignal('');
  const [recoveryCode, setRecoveryCode] = createSignal('');
  const [totpMode, setTotpMode] = createSignal<'totp' | 'recovery'>('totp');
  const passkeySupported = WebauthnAuthService.isSupported();

  createEffect(
    () => props.open,
    (isOpen) => {
      if (!isOpen) {
        setLoading(false);
        setError(null);
        setPassword('');
        setTotpCode('');
        setRecoveryCode('');
        setTotpMode('totp');
        return;
      }

      let cancelled = false;
      setLoading(true);
      setError(null);
      void (async () => {
        try {
          const resp = await StepUpAuthService.getOptions();
          if (cancelled) return;
          const nextOptions = resp.data;
          setOptions(nextOptions);
          if (nextOptions.methods.includes('passkey') && passkeySupported) {
            setMethod('passkey');
          } else if (nextOptions.methods.includes('totp')) {
            setMethod('totp');
          } else {
            setMethod('password');
          }
        } catch (e) {
          if (!cancelled) setError(extractApiError(e, 'Failed to load verification options'));
        } finally {
          if (!cancelled) setLoading(false);
        }
      })();

      return () => {
        cancelled = true;
      };
    }
  );

  const verify = async () => {
    setLoading(true);
    setError(null);
    try {
      if (method() === 'password') {
        await StepUpAuthService.verifyPassword(password());
      } else if (method() === 'totp') {
        await StepUpAuthService.verifyTotp({
          code: totpMode() === 'totp' ? totpCode() : '',
          recoveryCode: totpMode() === 'recovery' ? recoveryCode() : '',
        });
      } else {
        await WebauthnAuthService.verifyStepUpWithPasskey();
      }
      props.onVerified();
    } catch (e) {
      setError(extractApiError(e, 'Verification failed'));
    } finally {
      setLoading(false);
    }
  };

  const methods = () => options()?.methods || ['password'];

  return (
    <Dialog open={props.open} onOpenChange={props.onOpenChange}>
      <DialogContent size="sm">
        <DialogHeader>
          <DialogTitle>二次认证</DialogTitle>
        </DialogHeader>
        <DialogBody class="space-y-4">
          <p class="text-sm text-muted-foreground">
            {props.purpose || '这是高风险操作，请先完成一次身份确认。'}
          </p>

          <div class="flex flex-wrap gap-2">
            {methods().includes('password') && (
              <Button type="button" variant={method() === 'password' ? 'default' : 'outline'} onClick={() => setMethod('password')}>
                密码
              </Button>
            )}
            {methods().includes('totp') && (
              <Button type="button" variant={method() === 'totp' ? 'default' : 'outline'} onClick={() => setMethod('totp')}>
                TOTP
              </Button>
            )}
            {methods().includes('passkey') && passkeySupported && (
              <Button type="button" variant={method() === 'passkey' ? 'default' : 'outline'} onClick={() => setMethod('passkey')}>
                Passkey
              </Button>
            )}
          </div>

          {method() === 'password' && (
            <div class="space-y-2">
              <Label for="step-up-password">当前密码</Label>
              <Input
                id="step-up-password"
                type="password"
                value={password()}
                onChange={(e: any) => setPassword(e.target.value)}
                autocomplete="current-password"
                disabled={loading()}
              />
            </div>
          )}

          {method() === 'totp' && (
            <div class="space-y-3">
              <div class="flex gap-2">
                <Button type="button" variant={totpMode() === 'totp' ? 'default' : 'outline'} onClick={() => setTotpMode('totp')}>
                  验证码
                </Button>
                <Button type="button" variant={totpMode() === 'recovery' ? 'default' : 'outline'} onClick={() => setTotpMode('recovery')}>
                  恢复码
                </Button>
              </div>
              {totpMode() === 'totp' ? (
                <div class="space-y-2">
                  <Label for="step-up-totp">TOTP 验证码</Label>
                  <Input
                    id="step-up-totp"
                    name="totp"
                    type="text"
                    value={totpCode()}
                    onChange={(e: any) => setTotpCode(e.target.value)}
                    disabled={loading()}
                    inputmode="numeric"
                    autocomplete="one-time-code"
                    autocapitalize="none"
                    autocorrect="off"
                  />
                </div>
              ) : (
                <div class="space-y-2">
                  <Label for="step-up-recovery">恢复码</Label>
                  <Input
                    id="step-up-recovery"
                    name="recovery_code"
                    type="text"
                    value={recoveryCode()}
                    onChange={(e: any) => setRecoveryCode(e.target.value)}
                    disabled={loading()}
                    autocomplete="off"
                    autocapitalize="none"
                    autocorrect="off"
                  />
                </div>
              )}
            </div>
          )}

          {method() === 'passkey' && (
            <p class="text-sm text-muted-foreground">
              点击确认后将调用浏览器的 Passkey 验证。
            </p>
          )}

          {error() ? <p class="text-sm text-destructive">{error()}</p> : null}
        </DialogBody>
        <DialogFooter>
          <Button type="button" variant="outline" onClick={() => props.onOpenChange(false)} disabled={loading()}>
            取消
          </Button>
          <Button
            type="button"
            onClick={verify}
            disabled={
              loading() ||
              (method() === 'password' && !password().trim()) ||
              (method() === 'totp' && totpMode() === 'totp' && !totpCode().trim()) ||
              (method() === 'totp' && totpMode() === 'recovery' && !recoveryCode().trim())
            }
          >
            确认
          </Button>
        </DialogFooter>
      </DialogContent>
    </Dialog>
  );
}
