/**
 * 长按检测Hook
 * 用于移动端右键菜单触发
 * @module use-long-press
 */

import { onSettled } from "solid-js"

/**
 * 长按检测Hook配置
 */
interface UseLongPressOptions {
  /**
   * 长按阈值时间（毫秒）
   * @default 500
   */
  threshold?: number
}

/**
 * 长按检测Hook返回值
 */
interface UseLongPressReturn {
  onTouchStart: (event: TouchEvent) => void
  onTouchEnd: () => void
  onTouchMove: () => void
}

/**
 * 长按检测Hook
 * @param callback - 长按触发回调函数
 * @param options - 配置选项
 * @returns 触摸事件处理器
 * @example
 * const longPressHandlers = useLongPress(() => {
 *   console.log('Long press triggered!')
 * }, { threshold: 600 })
 *
 * <div {...longPressHandlers}>Long press me</div>
 */
export function useLongPress(
  callback: () => void,
  options: UseLongPressOptions = {}
): UseLongPressReturn {
  const threshold = options.threshold ?? 500
  let timer: ReturnType<typeof setTimeout> | undefined

  const start = (_event: TouchEvent) => {
    void _event
    timer = setTimeout(callback, threshold)
  }

  const stop = () => {
    if (timer) {
      clearTimeout(timer)
      timer = undefined
    }
  }

  onSettled(() => () => stop())

  return {
    onTouchStart: start,
    onTouchEnd: stop,
    onTouchMove: stop,
  }
}
