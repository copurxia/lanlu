import { createSignal } from 'solid-js';
import { StepUpDialog } from '@/components/auth/StepUpDialog';

export function useStepUpDialog() {
  const [open, setOpen] = createSignal(false);
  const [purpose, setPurpose] = createSignal<string>('');
  let resolver: ((verified: boolean) => void) | null = null;

  const closeWithResult = (verified: boolean) => {
    setOpen(false);
    const currentResolver = resolver;
    resolver = null;
    currentResolver?.(verified);
  };

  const requestStepUp = (purposeText?: string) => {
    // If a pending step-up exists, resolve it as cancelled before starting a new one
    const staleResolver = resolver;
    if (staleResolver) {
      resolver = null;
      staleResolver(false);
    }
    if (purposeText) {
      setPurpose(purposeText);
    }
    return new Promise<boolean>((resolve) => {
      resolver = resolve;
      setOpen(true);
    });
  };

  const dialog = (
    <StepUpDialog
      open={open()}
      purpose={purpose()}
      onOpenChange={(nextOpen) => {
        if (!nextOpen) {
          closeWithResult(false);
          return;
        }
        setOpen(true);
      }}
      onVerified={() => closeWithResult(true)}
    />
  );

  return {
    requestStepUp,
    stepUpDialog: dialog,
  };
}
