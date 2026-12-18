/**
 * 统一菜单组件
 * 根据设备类型自动选择合适的展示方式
 * @module unified-menu
 */

import { createMemo, createSignal } from "solid-js"
import type { UnifiedMenuProps } from "./unified-menu.types"
import { useMediaQuery } from "./hooks/use-media-query"
import { groupMenuItems } from "./utils/group-menu-items"
import { DesktopMenuRenderer } from "./desktop-menu-renderer"
import { MobileMenuRenderer } from "./mobile-menu-renderer"

/**
 * 统一菜单组件
 * @param props - 组件属性
 * @returns 菜单组件
 * @example
 * // 基础使用
 * <UnifiedMenu
 *   items={[
 *     { id: 'edit', label: 'Edit', icon: Edit },
 *     { id: 'delete', label: 'Delete', icon: Trash2, danger: true },
 *   ]}
 *   onSelect={(id) => console.log(id)}
 * >
 *   <Button>Open Menu</Button>
 * </UnifiedMenu>
 *
 * // 右键菜单
 * <UnifiedMenu
 *   trigger="context-menu"
 *   items={contextMenuItems}
 *   onSelect={handleAction}
 * />
 *
 * // 移动端抽屉菜单
 * <UnifiedMenu
 *   title="Options"
 *   items={options}
 *   onSelect={handleOption}
 * />
 */
export function UnifiedMenu(props: UnifiedMenuProps) {
  // 状态管理（支持受控和非受控模式）
  const [internalOpen, setInternalOpen] = createSignal(false)
  const [internalMenuPosition, setInternalMenuPosition] = createSignal({ x: 0, y: 0 })

  // 使用受控值或内部状态
  const open = () => props.open ?? internalOpen()
  const menuPosition = () => props.menuPosition ?? internalMenuPosition()
  const setOpen = (newOpen: boolean) => {
    if (props.open === undefined) {
      setInternalOpen(newOpen)
    }
  }
  const setMenuPosition = (newPosition: { x: number; y: number }) => {
    if (props.menuPosition === undefined) {
      setInternalMenuPosition(newPosition)
    }
  }

  // 响应式检测
  const desktopQuery = useMediaQuery("(min-width: 768px)")
  const isDesktop = () => {
    const value: unknown = desktopQuery
    return typeof value === "function" ? Boolean((value as () => boolean)()) : Boolean(value)
  }
  const effectiveMode = () => props.forceMode ?? (isDesktop() ? "desktop" : "mobile")

  // 菜单项分组处理
  const groupedItems = createMemo(() => groupMenuItems(props.items))

  // 事件处理
  const handleSelect = (id: string) => {
    props.onSelect?.(id)
    setOpen(false)
  }

  const handleOpenChange = (newOpen: boolean) => {
    setOpen(newOpen)
    props.onOpenChange?.(newOpen)
  }

  // 右键菜单处理
  const handleContextMenu = (event: MouseEvent) => {
    if (props.trigger === "context-menu") {
      event.preventDefault()
      setMenuPosition({ x: event.clientX, y: event.clientY })
      setOpen(true)
    }
  }

  const trigger = () => props.trigger ?? "click"
  const align = () => props.align ?? "start"
  const width = () => props.width ?? "auto"

  // 根据模式渲染不同组件
  return (
    <>
      {effectiveMode() === "desktop" ? (
        trigger() === "context-menu" ? (
          <DesktopMenuRenderer
            items={groupedItems()}
            trigger={trigger()}
            align={align()}
            width={width()}
            open={open()}
            onOpenChange={handleOpenChange}
            onSelect={handleSelect}
            menuPosition={menuPosition()}
            triggerElement={props.triggerElement}
            title={props.title}
            subtitle={props.subtitle}
          >
            {props.children}
          </DesktopMenuRenderer>
        ) : (
          <div onContextMenu={handleContextMenu}>
            <DesktopMenuRenderer
              items={groupedItems()}
              trigger={trigger()}
              align={align()}
              width={width()}
              open={open()}
              onOpenChange={handleOpenChange}
              onSelect={handleSelect}
              menuPosition={menuPosition()}
              triggerElement={props.triggerElement}
              title={props.title}
              subtitle={props.subtitle}
            >
              {props.children}
            </DesktopMenuRenderer>
          </div>
        )
      ) : (
        <div onContextMenu={handleContextMenu}>
          <MobileMenuRenderer
            items={groupedItems()}
            title={props.title}
            subtitle={props.subtitle}
            open={open()}
            onOpenChange={handleOpenChange}
            onSelect={handleSelect}
            triggerElement={props.triggerElement}
          >
            {props.children}
          </MobileMenuRenderer>
        </div>
      )}
    </>
  )
}
