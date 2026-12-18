import { createSignal, Show } from 'solid-js';
import { ConfirmDialog } from '@/components/ui/confirm-dialog';

type SimpleConfirmOptions = {
  title: string;
  description: string;
  confirmText?: string;
  cancelText?: string;
  variant?: 'default' | 'destructive';
};

type ConfirmState = {
  options: SimpleConfirmOptions | null;
  resolve: ((value: boolean) => void) | null;
};

export const useConfirm = () => {
  const [state, setState] = createSignal<ConfirmState>({ options: null, resolve: null });

  const confirm = (options: SimpleConfirmOptions): Promise<boolean> => {
    return new Promise((resolve) => {
      setState({ options, resolve });
    });
  };

  const handleClose = () => {
    setState({ options: null, resolve: null });
  };

  const handleConfirm = async () => {
    state().resolve?.(true);
    handleClose();
  };

  function ConfirmComponent() {
    return (
      <Show when={state().options}>
        {(opts) => (
          <ConfirmDialog
            open={true}
            onOpenChange={(open) => {
              if (!open) {
                state().resolve?.(false);
                handleClose();
              }
            }}
            title={opts().title}
            description={opts().description}
            confirmText={opts().confirmText}
            cancelText={opts().cancelText}
            variant={opts().variant}
            onConfirm={handleConfirm}
          />
        )}
      </Show>
    );
  }

  return { confirm, ConfirmComponent };
};
