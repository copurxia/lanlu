/**
 * 桌面端菜单渲染器
 * @module desktop-menu-renderer
 */

import { createMemo, createSignal, For, Show } from "solid-js"
import {
  DropdownMenu,
  DropdownMenuContent,
  DropdownMenuItem,
  DropdownMenuSeparator,
  DropdownMenuSub,
  DropdownMenuSubContent,
  DropdownMenuSubTrigger,
  DropdownMenuTrigger,
  DropdownMenuShortcut,
} from "@/components/ui/dropdown-menu"
import { cn } from "@/lib/utils/utils"
import type { DesktopMenuRendererProps, MenuItem, MenuItemGroup } from "./unified-menu.types"
import { menuItemVariants } from "./styles/menu-item-variants"

/**
 * 子菜单渲染器
 */
function SubMenuItemRenderer(props: {
  item: MenuItem
  onSelect: (id: string) => void
}) {
  return (
    <Show when={props.item.children}>
      {(children) => {
        const Icon = props.item.icon
        return (
          <DropdownMenuSub>
            <DropdownMenuSubTrigger
              disabled={props.item.disabled}
              class={cn(
                menuItemVariants({
                  variant: props.item.danger ? "danger" : "default",
                  disabled: props.item.disabled,
                }),
                "data-[state=open]:bg-accent"
              )}
            >
              {Icon && <Icon class="mr-2 h-4 w-4" />}
              <span>{props.item.label}</span>
            </DropdownMenuSubTrigger>
            <DropdownMenuSubContent>
              <For each={children()}>
                {(child) => {
                  const ChildIcon = child.icon
                  return (
                    <>
                      {child.separator && <DropdownMenuSeparator />}
                      {child.children ? (
                        <SubMenuItemRenderer item={child} onSelect={props.onSelect} />
                      ) : (
                        <DropdownMenuItem
                          disabled={child.disabled}
                          class={menuItemVariants({
                            variant: child.danger ? "danger" : "default",
                            disabled: child.disabled,
                          })}
                          onSelect={() => {
                            if (child.onClick) {
                              void child.onClick()
                            } else {
                              props.onSelect(child.id)
                            }
                          }}
                        >
                          {ChildIcon && <ChildIcon class="mr-2 h-4 w-4" />}
                          <span>{child.label}</span>
                          {child.shortcut && <DropdownMenuShortcut>{child.shortcut}</DropdownMenuShortcut>}
                        </DropdownMenuItem>
                      )}
                    </>
                  )
                }}
              </For>
            </DropdownMenuSubContent>
          </DropdownMenuSub>
        )
      }}
    </Show>
  )
}

/**
 * 菜单组渲染器
 */
function MenuItemGroupRenderer(props: {
  group: MenuItemGroup
  onSelect: (id: string) => void
  isLastGroup: boolean
}) {
  return (
    <>
      <For each={props.group.items}>
        {(item) => {
          const Icon = item.icon
          return (
            <>
              {item.separator && <DropdownMenuSeparator />}
              {item.customRender ? (
                item.customRender(item, () => props.onSelect(item.id))
              ) : item.children ? (
                <SubMenuItemRenderer item={item} onSelect={props.onSelect} />
              ) : (
                <DropdownMenuItem
                  disabled={item.disabled}
                  class={menuItemVariants({
                    variant: item.danger ? "danger" : "default",
                    disabled: item.disabled,
                  })}
                  onSelect={() => {
                    if (item.onClick) {
                      void item.onClick()
                    } else {
                      props.onSelect(item.id)
                    }
                  }}
                >
                  {Icon && <Icon class="mr-2 h-4 w-4" />}
                  <span>{item.label}</span>
                  {item.shortcut && <DropdownMenuShortcut>{item.shortcut}</DropdownMenuShortcut>}
                </DropdownMenuItem>
              )}
            </>
          )
        }}
      </For>
      {!props.isLastGroup && <DropdownMenuSeparator />}
    </>
  )
}

/**
 * 桌面端菜单渲染器组件
 */
export function DesktopMenuRenderer(props: DesktopMenuRendererProps) {
  const [triggerRect, setTriggerRect] = createSignal<DOMRect | undefined>()

  const contentStyle = createMemo(() => {
    const width = typeof props.width === "number" ? `${props.width}px` : props.width
    if (props.trigger === "context-menu") {
      return {
        width,
        position: "fixed",
        left: `${props.menuPosition.x}px`,
        top: `${props.menuPosition.y}px`,
      } as Record<string, string>
    }
    const rect = triggerRect()
    if (!rect) return { width } as Record<string, string>
    let left = rect.left
    if (props.align === "center") {
      left = rect.left + rect.width / 2
    } else if (props.align === "end") {
      left = rect.right
    }
    return {
      width,
      position: "fixed",
      left: `${left}px`,
      top: `${rect.bottom + 4}px`,
    } as Record<string, string>
  })

  const captureTriggerRect = (event: MouseEvent) => {
    const currentTarget = event.currentTarget as HTMLElement | null
    const target =
      (event.target as HTMLElement | null)?.closest?.('button, [role="button"], a') ??
      currentTarget
    if (target && typeof target.getBoundingClientRect === "function") {
      setTriggerRect(target.getBoundingClientRect())
    }
  }

  // 对于右键菜单，使用虚拟锚点定位
  if (props.trigger === "context-menu") {
    return (
      <DropdownMenu open={props.open} onOpenChange={props.onOpenChange}>
        <DropdownMenuContent
          align={props.align}
          side="bottom"
          style={contentStyle()}
        >
          {/* 用户信息头部 */}
          {props.title && (
            <div class="flex items-center justify-start gap-2 p-2">
              <div class="flex flex-col space-y-1 leading-none">
                <p class="font-medium">{props.title}</p>
                {props.subtitle && (
                  <p class="w-[200px] truncate text-sm text-muted-foreground">
                    {props.subtitle}
                  </p>
                )}
              </div>
            </div>
          )}
          <For each={props.items}>
            {(group, groupIndex) => (
              <MenuItemGroupRenderer
                group={group}
                onSelect={props.onSelect}
                isLastGroup={groupIndex() === props.items.length - 1}
              />
            )}
          </For>
        </DropdownMenuContent>
      </DropdownMenu>
    )
  }

  // 对于点击触发的菜单，使用正常的触发器
  return (
    <DropdownMenu open={props.open} onOpenChange={props.onOpenChange}>
      <DropdownMenuTrigger asChild>
        <span style={{ display: "contents" }} onClick={captureTriggerRect}>
          {props.triggerElement ?? props.children ?? (
            <button class="sr-only" style={{ width: "0px", height: "0px", padding: "0px", margin: "0px", overflow: "hidden", clip: "rect(0, 0, 0, 0)", "white-space": "nowrap", border: "0" }} />
          )}
        </span>
      </DropdownMenuTrigger>
      <DropdownMenuContent
        align={props.align}
        side="bottom"
        style={contentStyle()}
      >
        {/* 用户信息头部 */}
        {props.title && (
          <div class="flex items-center justify-start gap-2 p-2">
            <div class="flex flex-col space-y-1 leading-none">
              <p class="font-medium">{props.title}</p>
              {props.subtitle && (
                <p class="w-[200px] truncate text-sm text-muted-foreground">
                  {props.subtitle}
                </p>
              )}
            </div>
          </div>
        )}
        <For each={props.items}>
          {(group, groupIndex) => (
            <MenuItemGroupRenderer
              group={group}
              onSelect={props.onSelect}
              isLastGroup={groupIndex() === props.items.length - 1}
            />
          )}
        </For>
      </DropdownMenuContent>
    </DropdownMenu>
  )
}
