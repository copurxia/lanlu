import type { JSX } from '@solidjs/web';
import { createMemo, createSignal } from 'solid-js';
import { useNavigate } from '@solidjs/router';
import {
  BookOpen,
  CheckCircle,
  Download,
  Edit,
  Heart,
  RotateCcw,
  Square,
  Trash2,
} from '@lucide/solid';
import {
  DropdownMenu,
  DropdownMenuContent,
  DropdownMenuItem,
  DropdownMenuSeparator,
} from '@/components/ui/dropdown-menu';
import { BaseMediaCardEditController } from '@/components/ui/base-media-card-edit-controller';
import { useAuth } from '@/contexts/AuthContext';
import { useConfirmContext } from '@/contexts/ConfirmProvider';
import { useLanguage } from '@/contexts/LanguageContext';
import { useToast } from '@/hooks/use-toast';
import { ArchiveService } from '@/lib/services/archive-service';
import { FavoriteService } from '@/lib/services/favorite-service';
import { TankoubonService } from '@/lib/services/tankoubon-service';
import { appEvents, AppEvents } from '@/lib/utils/events';
import { logger } from '@/lib/utils/logger';
import { buildReaderPath } from '@/lib/utils/reader';

type HomeMediaItemType = 'archive' | 'tankoubon';

type RenderState = {
  readonly displayDescription: string;
  readonly displayTags: string;
  readonly displayTitle: string;
  readonly favoriteLoading: boolean;
  handleContextMenu: (event: MouseEvent) => void;
  handleContextMenuCapture: (event: MouseEvent) => void;
  readonly isFavorite: boolean;
  readonly isNew: boolean;
  navigateToReader: () => void;
  toggleFavorite: () => Promise<void>;
  toggleSelected: (nextSelected?: boolean) => void;
};

type SyncedValue<T> = {
  source: T;
  value: T;
} | null;

type Props = {
  children: (state: RenderState) => JSX.Element;
  description: string;
  id: string;
  isFavorite?: boolean;
  isNew?: boolean;
  progress?: number;
  readerTargetId?: string;
  selectable?: boolean;
  selected?: boolean;
  selectionMode?: boolean;
  tags: string;
  thumbnailAssetId?: number;
  title: string;
  type: HomeMediaItemType;
  onRequestEnterSelection?: () => void;
  onToggleSelect?: (selected: boolean) => void;
};

function resolveSyncedValue<T>(state: SyncedValue<T>, source: T): T {
  return state !== null && Object.is(state.source, source) ? state.value : source;
}

export function HomeMediaItemMenu(props: Props) {
  const navigate = useNavigate();
  const { t } = useLanguage();
  const auth = useAuth();
  const { error: showError } = useToast();
  const { confirm } = useConfirmContext();
  const baseDescription = () => props.description || '';
  const baseTags = () => props.tags || '';
  const baseFavorite = () => Boolean(props.isFavorite);
  const baseIsNew = () => Boolean(props.isNew);

  const [menuOpen, setMenuOpen] = createSignal(false);
  const [menuPosition, setMenuPosition] = createSignal({ x: 0, y: 0 });
  const [displayTitleState, setDisplayTitleState] = createSignal<SyncedValue<string>>(null);
  const [displayDescriptionState, setDisplayDescriptionState] = createSignal<SyncedValue<string>>(null);
  const [displayTagsState, setDisplayTagsState] = createSignal<SyncedValue<string>>(null);
  const [favoriteState, setFavoriteState] = createSignal<SyncedValue<boolean>>(null);
  const [isNewState, setIsNewState] = createSignal<SyncedValue<boolean>>(null);
  const [favoriteLoading, setFavoriteLoading] = createSignal(false);
  const [isNewStatusLoading, setIsNewStatusLoading] = createSignal(false);
  const [deleting, setDeleting] = createSignal(false);
  const [editOpen, setEditOpen] = createSignal(false);

  const isAdmin = () => auth.user?.isAdmin === true;
  const canEdit = () => auth.isAuthenticated;
  const canDelete = () => props.type === 'archive' ? isAdmin() : auth.isAuthenticated;
  const detailPath = () => props.type === 'archive' ? `/archive?id=${props.id}` : `/tankoubon?id=${props.id}`;
  const readerPath = () => props.readerTargetId
    ? buildReaderPath(props.readerTargetId, props.type === 'archive' ? props.progress : undefined, props.type !== 'archive' ? props.id : undefined)
    : detailPath();
  const menuActionDisabled = () => deleting();
  const displayTitle = createMemo(() => resolveSyncedValue(displayTitleState(), props.title));
  const displayDescription = createMemo(() => resolveSyncedValue(displayDescriptionState(), baseDescription()));
  const displayTags = createMemo(() => resolveSyncedValue(displayTagsState(), baseTags()));
  const isFavorite = createMemo(() => resolveSyncedValue(favoriteState(), baseFavorite()));
  const isNew = createMemo(() => resolveSyncedValue(isNewState(), baseIsNew()));

  const emitRefresh = () => {
    appEvents.emit(AppEvents.ARCHIVES_REFRESH);
  };

  const navigateToReader = () => {
    navigate(readerPath());
  };

  const toggleSelected = (nextSelected?: boolean) => {
    if (!props.selectable || !props.onToggleSelect) return;
    const value = typeof nextSelected === 'boolean' ? nextSelected : !(props.selected ?? false);
    if (value && !(props.selectionMode ?? false)) props.onRequestEnterSelection?.();
    props.onToggleSelect(value);
  };

  const toggleFavorite = async () => {
    if (favoriteLoading()) return;
    setFavoriteLoading(true);
    const currentFavorite = isFavorite();
    try {
      const success = props.type === 'archive'
        ? await FavoriteService.setFavorite('archive', props.id, !currentFavorite)
        : await FavoriteService.setFavorite('tankoubon', props.id, !currentFavorite);
      if (success) {
        setFavoriteState({ source: baseFavorite(), value: !currentFavorite });
      }
    } catch (error) {
      logger.operationFailed('toggle favorite from home menu', error, { id: props.id, type: props.type });
    } finally {
      setFavoriteLoading(false);
    }
  };

  const handleContextMenuCapture = (event: MouseEvent) => {
    event.preventDefault();
  };

  const handleContextMenu = (event: MouseEvent) => {
    event.preventDefault();
    event.stopPropagation();
    if (props.selectionMode) return;
    setMenuPosition({ x: event.clientX, y: event.clientY });
    setMenuOpen(true);
  };

  const handleDownload = () => {
    if (props.type !== 'archive') return;
    void ArchiveService.downloadArchive(props.id);
  };

  const handleToggleReadStatus = async () => {
    if (props.type !== 'archive' || isNewStatusLoading()) return;
    const currentIsNew = isNew();
    setIsNewStatusLoading(true);
    try {
      if (currentIsNew) {
        await ArchiveService.clearIsNew(props.id);
      } else {
        await ArchiveService.setIsNew(props.id);
      }
      setIsNewState({ source: baseIsNew(), value: !currentIsNew });
      emitRefresh();
    } catch (error) {
      logger.operationFailed('toggle archive read status from home menu', error, { id: props.id });
      showError(currentIsNew ? t('archive.markAsReadFailed') : t('archive.markAsNewFailed'));
    } finally {
      setIsNewStatusLoading(false);
    }
  };

  const handleOpenEdit = () => {
    if (!canEdit()) {
      showError(t('library.loginRequired'));
      return;
    }
    setEditOpen(true);
  };

  // Optimistically update the card display after the shared edit controller saves.
  // The controller itself handles metadata fetching, uploads, saving and emits
  // ARCHIVES_REFRESH, so here we only mirror the saved values onto the card.
  const handleEditSaved = (next: { summary: string; tags: string; title: string }) => {
    if (next.title) setDisplayTitleState({ source: props.title, value: next.title });
    setDisplayDescriptionState({ source: baseDescription(), value: next.summary });
    setDisplayTagsState({ source: baseTags(), value: next.tags });
  };

  const handleDelete = async () => {
    if (!canDelete()) {
      showError(props.type === 'archive' ? t('common.accessDenied') : t('library.loginRequired'));
      return;
    }
    if (deleting()) return;

    const currentTitle = displayTitle();
    const confirmed = await confirm({
      title: props.type === 'archive' ? t('common.delete') : t('tankoubon.deleteConfirmTitle'),
      description: props.type === 'archive'
        ? `${t('common.delete')} ${t('archive.archiveLabel')}: "${currentTitle}"`
        : t('tankoubon.deleteConfirmMessage'),
      confirmText: t('common.delete'),
      cancelText: t('common.cancel'),
      variant: 'destructive',
    });
    if (!confirmed) return;

    setDeleting(true);
    try {
      if (props.type === 'archive') {
        await ArchiveService.deleteArchive(props.id);
      } else {
        await TankoubonService.deleteTankoubon(props.id);
      }
      emitRefresh();
    } catch (error) {
      logger.operationFailed('delete from home menu', error, { id: props.id, type: props.type });
      showError(t('common.error'));
    } finally {
      setDeleting(false);
    }
  };

  const readStatusLabel = () => isNew() ? t('archive.markAsRead') : t('archive.markAsNew');

  const renderState: RenderState = {
    get displayDescription() {
      return displayDescription();
    },
    get displayTags() {
      return displayTags();
    },
    get displayTitle() {
      return displayTitle();
    },
    get favoriteLoading() {
      return favoriteLoading();
    },
    handleContextMenu,
    handleContextMenuCapture,
    get isFavorite() {
      return isFavorite();
    },
    get isNew() {
      return isNew();
    },
    navigateToReader,
    toggleFavorite,
    toggleSelected,
  };

  return (
    <>
      <DropdownMenu open={menuOpen()} onOpenChange={(open: boolean) => setMenuOpen(open)}>
        <DropdownMenuContent
          align="start"
          side="bottom"
          class="w-52"
          style={{
            position: 'fixed',
            left: menuPosition().x,
            top: menuPosition().y,
          }}
        >
          {props.selectable && !props.selectionMode ? (
            <>
              <DropdownMenuItem
                onSelect={() => {
                  toggleSelected(true);
                }}
              >
                <Square class="mr-2 h-4 w-4" />
                {t('home.useMultiSelect')}
              </DropdownMenuItem>
              <DropdownMenuSeparator />
            </>
          ) : null}

          <DropdownMenuItem disabled={!props.readerTargetId} onSelect={() => navigateToReader()}>
            <BookOpen class="mr-2 h-4 w-4" />
            {t('archive.startReading')}
          </DropdownMenuItem>

          {props.type === 'archive' ? (
            <>
              <DropdownMenuItem onSelect={handleDownload}>
                <Download class="mr-2 h-4 w-4" />
                {t('archive.download')}
              </DropdownMenuItem>
              <DropdownMenuItem
                disabled={menuActionDisabled() || isNewStatusLoading()}
                onSelect={() => {
                  void handleToggleReadStatus();
                }}
              >
                {isNew() ? <CheckCircle class="mr-2 h-4 w-4" /> : <RotateCcw class="mr-2 h-4 w-4" />}
                {isNewStatusLoading() ? t('common.loading') : readStatusLabel()}
              </DropdownMenuItem>
            </>
          ) : null}

          <DropdownMenuItem
            disabled={menuActionDisabled() || favoriteLoading()}
            onSelect={() => {
              void toggleFavorite();
            }}
          >
            <Heart class={`mr-2 h-4 w-4 ${isFavorite() ? 'fill-current text-red-500' : ''}`} />
            {favoriteLoading() ? t('common.loading') : isFavorite() ? t('common.unfavorite') : t('common.favorite')}
          </DropdownMenuItem>

          <DropdownMenuSeparator />

          <DropdownMenuItem disabled={menuActionDisabled() || !canEdit()} onSelect={handleOpenEdit}>
            <Edit class="mr-2 h-4 w-4" />
            {t('common.edit')}
          </DropdownMenuItem>
          <DropdownMenuItem
            disabled={menuActionDisabled() || !canDelete()}
            class="text-destructive focus:text-destructive"
            onSelect={() => {
              void handleDelete();
            }}
          >
            <Trash2 class="mr-2 h-4 w-4" />
            {deleting() ? t('common.loading') : t('common.delete')}
          </DropdownMenuItem>
        </DropdownMenuContent>
      </DropdownMenu>

      {props.children(renderState)}

      {editOpen() ? (
        <BaseMediaCardEditController
          id={props.id}
          type={props.type}
          initialTitle={displayTitle()}
          initialSummary={displayDescription()}
          initialTags={displayTags()}
          thumbnailAssetId={props.thumbnailAssetId}
          onOpenChange={(open) => setEditOpen(open)}
          onSaved={handleEditSaved}
        />
      ) : null}
    </>
  );
}
