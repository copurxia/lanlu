import { createSignal, Show } from 'solid-js';
import { X } from '@lucide/solid';
import { Card, CardContent } from '@/components/ui/card';

type Props = {
  title: string;
  coverAssetId?: number;
  noCoverLabel: string;
};

export function ArchiveCoverCard(props: Props) {
  const [imageModalOpen, setImageModalOpen] = createSignal(false);
  const [coverError, setCoverError] = createSignal(false);
  const coverSrc = () => (props.coverAssetId && props.coverAssetId > 0 ? `/api/assets/${props.coverAssetId}` : '');

  return (
    <Card>
      <CardContent class="p-4 lg:p-6">
        <div class="aspect-3/4 bg-muted relative max-w-[280px] sm:max-w-[360px] lg:max-w-none mx-auto lg:mx-0 group">
          <div class="relative w-full h-full">
            <Show when={!coverError() && coverSrc().length > 0}>
              <img
                src={coverSrc()}
                alt={props.title}
                class="absolute inset-0 h-full w-full object-cover rounded-md cursor-pointer transition-all duration-300 hover:scale-105 hover:shadow-xl active:scale-95"
                onClick={() => setImageModalOpen(true)}
                onError={() => setCoverError(true)}
              />
            </Show>
          </div>

          <div
            class={`absolute inset-0 bg-muted rounded-md items-center justify-center ${coverError() ? 'flex' : 'hidden'}`}
          >
            <div class="text-center text-muted-foreground">
              <div class="text-3xl mb-2">📚</div>
              <div class="text-sm">{props.noCoverLabel}</div>
            </div>
          </div>

          <Show when={!coverError() && coverSrc().length > 0}>
            <div class="absolute inset-0 bg-black bg-opacity-0 group-hover:bg-opacity-10 transition-all duration-300 rounded-md flex items-center justify-center pointer-events-none">
              <div class="opacity-0 group-hover:opacity-100 transition-opacity duration-300 bg-white bg-opacity-90 text-gray-800 px-3 py-1 rounded-full text-sm font-medium">
                点击查看大图
              </div>
            </div>
          </Show>
        </div>

        <Show when={imageModalOpen() && !coverError() && coverSrc().length > 0}>
          <div
            class="fixed inset-0 bg-black bg-opacity-75 z-9999 flex items-center justify-center p-4"
            onClick={() => setImageModalOpen(false)}
          >
            <div class="relative max-w-4xl max-h-full">
              <img
                src={coverSrc()}
                alt={props.title}
                width={800}
                height={1066}
                class="max-w-full max-h-[90vh] w-auto h-auto object-contain rounded-lg"
                onError={() => setCoverError(true)}
              />
              <button
                class="absolute top-2 right-2 bg-white bg-opacity-20 hover:bg-opacity-30 text-white rounded-full p-2"
                onClick={() => setImageModalOpen(false)}
              >
                <X class="w-6 h-6" />
              </button>
            </div>
          </div>
        </Show>
      </CardContent>
    </Card>
  );
}
