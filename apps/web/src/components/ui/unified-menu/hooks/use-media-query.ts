/**
 * 媒体查询Hook
 * 用于检测设备类型和屏幕尺寸
 * @module use-media-query
 */

import { createSignal, createTrackedEffect, type Accessor } from "solid-js"

/**
 * 媒体查询Hook
 * @param query - 媒体查询字符串
 * @returns 是否匹配的只读访问器
 * @example
 * const isDesktop = useMediaQuery('(min-width: 768px)')
 * // isDesktop()
 */
export function useMediaQuery(query: string): Accessor<boolean> {
  const getInitialMatches = () => {
    if (typeof window === "undefined") return false
    if (typeof window.matchMedia !== "function") return false
    return window.matchMedia(query).matches
  }

  const [matches, setMatches] = createSignal(getInitialMatches())

  createTrackedEffect(() => {
    // SSR环境检查
    if (typeof window === "undefined") return
    if (typeof window.matchMedia !== "function") return

    const media = window.matchMedia(query)
    setMatches(media.matches)

    const listener = (event: MediaQueryListEvent) => {
      setMatches(event.matches)
    }

    media.addEventListener("change", listener)
    return () => media.removeEventListener("change", listener)
  })

  return matches
}
