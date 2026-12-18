/**
 * MediaCardActions组件 - 使用UnifiedMenu实现
 * @module media-card-actions
 */

import { createMemo } from 'solid-js'
import { BookOpen, CheckCircle, Download, Edit, Heart, RotateCcw, Square, Trash2 } from '@lucide/solid'
import { UnifiedMenu, type MenuItem } from '@/components/ui/unified-menu'
import type { BaseMediaCardType } from '@/components/ui/base-media-card.types'

type MediaCardActionsProps = {
  canDelete: boolean
  canEdit: boolean
  canToggleFavorite: boolean
  deleting: boolean
  favoriteLoading: boolean
  isFavorite: boolean
  isNew: boolean
  isNewStatusLoading: boolean
  menuOpen: boolean
  menuPosition: { x: number; y: number }
  onDelete: () => Promise<void>
  onDownload: () => void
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
  t: (key: string) => string
  type: BaseMediaCardType
}

export function MediaCardActions(props: MediaCardActionsProps) {
  const menuActionDisabled = () => props.deleting

  // 构建菜单项配置
  const menuItems = createMemo<MenuItem[]>(() => [
    // 多选模式
    ...(props.selectable && !props.selectionMode
      ? [
          {
            id: 'use-multi-select',
            label: props.t('home.useMultiSelect'),
            icon: Square,
            separator: true,
          },
        ]
      : []),
    // 开始阅读
    {
      id: 'start-reading',
      label: props.t('archive.startReading'),
      icon: BookOpen,
      disabled: !props.readerTargetId,
    },
    // Archive类型特有操作
    ...(props.type === 'archive'
      ? [
          {
            id: 'download',
            label: props.t('archive.download'),
            icon: Download,
            group: 'actions',
          },
          {
            id: 'toggle-read-status',
            label: props.readStatusText,
            icon: props.isNew ? CheckCircle : RotateCcw,
            disabled: menuActionDisabled() || props.isNewStatusLoading,
            group: 'actions',
          },
        ]
      : []),
    // 收藏
    {
      id: 'toggle-favorite',
      label: props.favoriteLoading
        ? props.t('common.loading')
        : props.isFavorite
          ? props.t('common.unfavorite')
          : props.t('common.favorite'),
      icon: Heart,
      disabled: menuActionDisabled() || props.favoriteLoading || !props.canToggleFavorite,
      group: 'actions',
      customRender: (item, close) => (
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
    // 编辑
    {
      id: 'edit',
      label: props.t('common.edit'),
      icon: Edit,
      disabled: menuActionDisabled() || !props.canEdit,
      group: 'management',
    },
    // 删除
    {
      id: 'delete',
      label: props.deleting ? props.t('common.loading') : props.t('common.delete'),
      icon: Trash2,
      danger: true,
      disabled: menuActionDisabled() || !props.canDelete,
      group: 'management',
    },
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
