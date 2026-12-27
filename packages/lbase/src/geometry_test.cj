package lbase

// @Derive[Equatable] 替代手写 ==/!= 后的值语义回归（含 alpha 通道与 withAlpha）。
@Test
func colorDerivedEqualityTest() {
    let a = Color.rgb(1, 2, 3)
    let same = Color(1u8, 2u8, 3u8, 255u8)
    let translucent = a.withAlpha(128)
    @Expect(a, same)
    @Assert(a == same)
    @Assert(!(a != same))
    @Assert(a != translucent)
    @Expect(translucent.a, 128u8)
}

@Test
func colorLerpKeepsAlphaEndpointsTest() {
    let black = Color.rgba(0, 0, 0, 0)
    let white = Color.rgba(100, 200, 300, 250)
    let mid = black.lerp(white, 0.5)
    @Expect(white.b, 255u8)
    // 各通道向 255/2=127.5 插值后按 Int64 截断为 127。
    @Expect(mid, Color.rgba(50, 100, 127, 125))
}
