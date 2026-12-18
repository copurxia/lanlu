import type { ParentComponent } from 'solid-js';
import { confirm } from '@/lib/ui/feedback';
export type { ConfirmOptions } from '@/lib/ui/feedback-runtime';

export const ConfirmProvider: ParentComponent = (props) => {
  return <>{props.children}</>;
};

export function useConfirmContext() {
  return { confirm };
}
