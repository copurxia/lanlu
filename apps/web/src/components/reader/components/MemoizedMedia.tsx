import { RawImage } from '@/components/ui/raw-image';
import { omit } from 'solid-js';

type ImgFetchPriority = 'high' | 'low' | 'auto';

type MemoizedImageProps = {
  src?: string;
  alt?: string;
  class?: string;
  style?: any;
  decoding?: 'sync' | 'async' | 'auto';
  loading?: 'eager' | 'lazy';
  fetchPriority?: ImgFetchPriority;
  ref?: (el: HTMLImageElement | null) => void;
  [key: string]: any;
};

export function MemoizedImage(props: MemoizedImageProps) {
  const rest = omit(props, 'src', 'alt', 'class', 'style', 'decoding', 'loading', 'fetchPriority', 'ref');
  return (
    <RawImage
      ref={props.ref}
      src={props.src}
      alt={props.alt}
      class={props.class}
      style={props.style}
      decoding={props.decoding}
      loading={props.loading}
      fetchPriority={props.fetchPriority}
      {...rest}
    />
  );
}

export function MemoizedVideo(props: {
  src: string;
  class?: string;
  style?: any;
  showNativeControls?: boolean;
  onLoadedData?: () => void;
  onError?: () => void;
  onVideoClick?: () => void;
  onEnded?: () => void;
  ref?: (el: HTMLVideoElement | null) => void;
}) {
  const handleTogglePlay = (e: MouseEvent & { currentTarget: HTMLVideoElement }) => {
    e.stopPropagation();
    const video = e.currentTarget;
    if (video.paused) {
      void video.play().catch(() => {});
    } else {
      video.pause();
    }
    // 通知父容器视频被点击，让父容器处理工具栏显示/隐藏
    props.onVideoClick?.();
  };

  const handleTouchStart = (e: TouchEvent) => {
    if (!props.showNativeControls) {
      e.stopPropagation();
      // 触摸时也通知父容器
      props.onVideoClick?.();
    }
  };

  return (
    <video
      ref={props.ref}
      src={props.src}
      controls={props.showNativeControls ?? false}
      playsinline
      preload="metadata"
      class={props.class}
      style={props.style}
      onLoadedData={props.onLoadedData}
      onError={props.onError}
      onEnded={props.onEnded}
      onClick={props.showNativeControls ? undefined : handleTogglePlay}
      onTouchStart={handleTouchStart}
    />
  );
}

export function MemoizedAudio(props: {
  src: string;
  class?: string;
  style?: any;
  showNativeControls?: boolean;
  onLoadedData?: () => void;
  onError?: () => void;
  ref?: (el: HTMLAudioElement | null) => void;
}) {
  return (
    <audio
      ref={props.ref}
      src={props.src}
      controls={props.showNativeControls ?? false}
      preload="metadata"
      class={props.class}
      style={props.style}
      onLoadedData={props.onLoadedData}
      onError={props.onError}
    />
  );
}
