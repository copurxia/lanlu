import { onSettled } from 'solid-js';
import { Toaster } from 'solid-sonner';
import { useConfirm } from '@/hooks/use-confirm';
import { setConfirmHandler } from '@/lib/ui/feedback-runtime';

export function FeedbackHost(props: { onReady?: () => void }) {
  const { confirm, ConfirmComponent } = useConfirm();

  onSettled(() => {
    setConfirmHandler(confirm);
    props.onReady?.();
    return () => {
      setConfirmHandler(null);
    };
  });

  return (
    <>
      <ConfirmComponent />
      <Toaster position="top-center" richColors />
    </>
  );
}
