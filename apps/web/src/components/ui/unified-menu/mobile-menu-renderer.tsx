/**
 * 移动端菜单渲染器
 * @module mobile-menu-renderer
 */

import { createSignal, For, Show } from "solid-js"
import { Button } from "@/components/ui/button"
import {
  Sheet,
  SheetContent,
  SheetHeader,
  SheetTitle,
} from "@/components/ui/sheet"
import { cn } from "@/lib/utils/utils"
import { ChevronLeft } from '@lucide/solid'
import type { MobileMenuRendererProps, MenuItem, MenuItemGroup } from "./unified-menu.types"
import { mobileMenuItemVariants } from "./styles/menu-item-variants"

/**
 * 移动端子菜单渲染器
 */
function MobileSubMenuItemRenderer(props: {
  item: MenuItem
  onSelect: (id: string) => void
  onBack: () => void
}) {
  const [showSubMenu, setShowSubMenu] = createSignal(false)

  return (
    <Show when={props.item.children}>
      {(children) => {
        const Icon = props.item.icon
        return (
          <>
            <button
              disabled={props.item.disabled}
              class={cn(
                mobileMenuItemVariants({
                  variant: props.item.danger ? "danger" : "default",
                  disabled: props.item.disabled,
                }),
                "px-2 py-2.5 focus:outline-none",
                props.item.danger
                  ? "active:bg-destructive/10 active:text-destructive"
                  : "active:bg-accent active:text-accent-foreground"
              )}
              onClick={() => setShowSubMenu(true)}
            >
              {Icon && <Icon class="mr-2 h-4 w-4" />}
              <span class="flex-1 text-left">{props.item.label}</span>
              <ChevronLeft class="ml-auto h-4 w-4 rotate-180" />
            </button>

            <Show when={showSubMenu()}>
              <div class="fixed inset-0 z-[60] bg-background">
                <div class="flex h-full flex-col">
                  <div class="flex items-center border-b px-4 py-3">
                    <Button
                      variant="ghost"
                      size="sm"
                      onClick={() => setShowSubMenu(false)}
                      class="mr-2"
                    >
                      <ChevronLeft class="h-4 w-4" />
                    </Button>
                    <span class="text-lg font-semibold">{props.item.label}</span>
                  </div>
                  <div class="flex-1 overflow-y-auto p-2">
                    <For each={children()}>
                      {(child) => {
                        const ChildIcon = child.icon
                        return (
                          <>
                            {child.separator && <div class="my-2 h-px bg-border" />}
                            {child.children ? (
                              <MobileSubMenuItemRenderer
                                item={child}
                                onSelect={props.onSelect}
                                onBack={() => setShowSubMenu(false)}
                              />
                            ) : (
                              <button
                                disabled={child.disabled}
                                class={cn(
                                  mobileMenuItemVariants({
                                    variant: child.danger ? "danger" : "default",
                                    disabled: child.disabled,
                                  }),
                                  "px-2 py-2.5 focus:outline-none",
                                  child.danger
                                    ? "active:bg-destructive/10 active:text-destructive"
                                    : "active:bg-accent active:text-accent-foreground"
                                )}
                                onClick={() => {
                                  if (child.onClick) {
                                    void child.onClick()
                                  } else {
                                    props.onSelect(child.id)
                                  }
                                  setShowSubMenu(false)
                                  props.onBack()
                                }}
                              >
                                {ChildIcon && <ChildIcon class="mr-2 h-4 w-4" />}
                                <span>{child.label}</span>
                              </button>
                            )}
                          </>
                        )
                      }}
                    </For>
                  </div>
                </div>
              </div>
            </Show>
          </>
        )
      }}
    </Show>
  )
}

/**
 * 移动端菜单组渲染器
 */
function MobileMenuItemGroupRenderer(props: {
  group: MenuItemGroup
  onSelect: (id: string) => void
  isLastGroup: boolean
  onClose: () => void
}) {
  return (
    <>
      <For each={props.group.items}>
        {(item) => {
          const Icon = item.icon
          return (
            <>
              {item.separator && <div class="my-2 h-px bg-border" />}
              {item.customRender ? (
                item.customRender(item, () => {
                  props.onSelect(item.id)
                  props.onClose()
                })
              ) : item.children ? (
                <MobileSubMenuItemRenderer
                  item={item}
                  onSelect={props.onSelect}
                  onBack={props.onClose}
                />
              ) : (
                <button
                  disabled={item.disabled}
                  class={cn(
                    mobileMenuItemVariants({
                      variant: item.danger ? "danger" : "default",
                      disabled: item.disabled,
                    }),
                    "px-2 py-2.5 focus:outline-none",
                    item.danger
                      ? "active:bg-destructive/10 active:text-destructive"
                      : "active:bg-accent active:text-accent-foreground"
                  )}
                  onClick={() => {
                    if (item.onClick) {
                      void item.onClick()
                    } else {
                      props.onSelect(item.id)
                    }
                    props.onClose()
                  }}
                >
                  {Icon && <Icon class="mr-2 h-4 w-4" />}
                  <span>{item.label}</span>
                </button>
              )}
            </>
          )
        }}
      </For>
      {!props.isLastGroup && <div class="my-2 h-px bg-border" />}
    </>
  )
}

/**
 * 移动端菜单渲染器组件
 */
export function MobileMenuRenderer(props: MobileMenuRendererProps) {
  const handleClose = () => {
    props.onOpenChange(false)
  }

  const triggerContent = () => props.triggerElement ?? props.children

  return (
    <>
      <Show when={triggerContent()}>
        {/* 包裹触发元素并添加onClick事件 */}
        <span style={{ display: "contents" }} onClick={() => props.onOpenChange(true)}>
          {triggerContent()}
        </span>
      </Show>
      <Sheet open={props.open} onOpenChange={props.onOpenChange}>
        <SheetContent side="bottom" class="h-auto max-h-[80vh]" showCloseButton={false}>
          {/* 拖拽指示器 */}
          <div class="mx-auto mt-2 h-1.5 w-12 rounded-full bg-muted" />
          {props.title && (
            <SheetHeader class="pb-1.5 pt-2">
              <SheetTitle class="text-center">{props.title}</SheetTitle>
              {props.subtitle && (
                <p class="text-center text-sm text-muted-foreground">{props.subtitle}</p>
              )}
            </SheetHeader>
          )}
          <div class="flex flex-col gap-0.5 overflow-y-auto pb-2">
            <For each={props.items}>
              {(group, groupIndex) => (
                <MobileMenuItemGroupRenderer
                  group={group}
                  onSelect={props.onSelect}
                  isLastGroup={groupIndex() === props.items.length - 1}
                  onClose={handleClose}
                />
              )}
            </For>
          </div>
        </SheetContent>
      </Sheet>
    </>
  )
}
