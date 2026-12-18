/**
 * MediaCardActions组件 - 使用UnifiedMenu实现
 * 支持桌面端下拉菜单和移动端抽屉式菜单
 * @module media-card-actions
 */

import { createMemo } from 'solid-js'
import { BookOpen, CheckCircle, Download, Edit, FolderPlus, Heart, RotateCcw, Square, Trash2 } from '@lucide/solid'
import { UnifiedMenu, type MenuItem } from '@/components/ui/unified-menu'
import type { BaseMediaCardType } from '@/components/ui/base-media-card.types'

type MediaCardActionsProps = {
  canDelete: boolean
  canDownload?: boolean
  canEdit: boolean
  canToggleFavorite: boolean
  deleting: boolean
  extraMenuItems?: MenuItem[]
  favoriteLoading: boolean
  isFavorite: boolean
  isNew: boolean
  isNewStatusLoading: boolean
  menuOpen: boolean
  menuPosition: { x: number; y: number }
  onDelete: () => Promise<void>
  onDownload: () => void
  onAddToCategory?: () => void
  hideDownloadAction?: boolean
  onOpenChange: (open: boolean) => void
  onOpenEdit: () => void
  onToggleFavorite: () => Promise<void>
  onToggleReadStatus: () => Promise<void>
  onUseMultiSelect: () => void
  onStartReading: () => void
  readStatusText: string
  readerTargetId: string
  selectable: boolean
  selectionMode: boolean
  showDeleteAction?: boolean
  showEditAction?: boolean
  showFavoriteAction?: boolean
  showReadStatusAction?: boolean
  t: (key: string) => string
  type: BaseMediaCardType
}

export function MediaCardActions(props: MediaCardActionsProps) {
  const menuActionDisabled = () => props.deleting
  const showDeleteAction = () => props.showDeleteAction ?? true
  const showEditAction = () => props.showEditAction ?? true
  const showFavoriteAction = () => props.showFavoriteAction ?? true
  const showReadStatusAction = () => props.showReadStatusAction ?? true

  // 构建菜单项配置
  const menuItems = createMemo<MenuItem[]>(() => [
    // 多选模式
    ...(props.selectable && !props.selectionMode
      ? [
          {
            id: 'use-multi-select',
            label: props.t('home.useMultiSelect'),
            icon: Square,
          },
        ]
      : []),
    // 开始阅读
    {
      id: 'start-reading',
      label: props.t('archive.startReading'),
      icon: BookOpen,
      disabled: !props.readerTargetId,
      // 如果有"使用多选"，则在"开始阅读"前添加分割线
      separator: props.selectable && !props.selectionMode,
    },
    ...(props.onAddToCategory
      ? [
          {
            id: 'add-to-category',
            label: props.t('archive.addToCategory'),
            icon: FolderPlus,
          },
        ]
      : []),
    // Archive类型特有操作
    ...((props.type === 'archive' || props.canDownload) && !props.hideDownloadAction
      ? [
          {
            id: 'download',
            label: props.t('archive.download'),
            icon: Download,
            disabled: !props.canDownload,
          },
        ]
      : []),
    ...(props.type === 'archive' && showReadStatusAction()
      ? [
          {
            id: 'toggle-read-status',
            label: props.readStatusText,
            icon: props.isNew ? CheckCircle : RotateCcw,
            disabled: menuActionDisabled() || props.isNewStatusLoading,
          },
        ]
      : []),
    ...(showFavoriteAction()
      ? [
          {
            id: 'toggle-favorite',
            label: props.favoriteLoading
              ? props.t('common.loading')
              : props.isFavorite
                ? props.t('common.unfavorite')
                : props.t('common.favorite'),
            icon: Heart,
            disabled: menuActionDisabled() || props.favoriteLoading || !props.canToggleFavorite,
            customRender: (item: MenuItem, close: () => void) => (
              <button
                class="relative flex w-full cursor-default select-none items-center rounded-sm px-2 py-1.5 text-sm outline-hidden transition-colors focus:bg-accent focus:text-accent-foreground data-disabled:pointer-events-none data-disabled:opacity-50"
                disabled={item.disabled}
                onClick={() => {
                  void props.onToggleFavorite()
                  close()
                }}
              >
                <Heart class={`mr-2 h-4 w-4 ${props.isFavorite ? 'fill-current text-red-500' : ''}`} />
                <span>{item.label}</span>
              </button>
            ),
          },
        ]
      : []),
    ...(showEditAction()
      ? [
          {
            id: 'edit',
            label: props.t('common.edit'),
            icon: Edit,
            disabled: menuActionDisabled() || !props.canEdit,
            separator: true,
          },
        ]
      : []),
    ...(props.extraMenuItems ?? []),
    ...(showDeleteAction()
      ? [
          {
            id: 'delete',
            label: props.deleting ? props.t('common.loading') : props.t('common.delete'),
            icon: Trash2,
            danger: true,
            disabled: menuActionDisabled() || !props.canDelete,
            group: 'management',
          },
        ]
      : []),
  ])

  // 处理菜单选择
  const handleSelect = (id: string) => {
    switch (id) {
      case 'use-multi-select':
        props.onUseMultiSelect()
        break
      case 'start-reading':
        props.onStartReading()
        break
      case 'download':
        props.onDownload()
        break
      case 'add-to-category':
        props.onAddToCategory?.()
        break
      case 'toggle-read-status':
        void props.onToggleReadStatus()
        break
      case 'edit':
        props.onOpenEdit()
        break
      case 'delete':
        void props.onDelete()
        break
    }
  }

  return (
    <UnifiedMenu
      items={menuItems()}
      trigger="context-menu"
      align="start"
      width={208}
      open={props.menuOpen}
      onOpenChange={props.onOpenChange}
      onSelect={handleSelect}
      menuPosition={props.menuPosition}
    />
  )
}
