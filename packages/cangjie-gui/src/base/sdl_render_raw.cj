package cui.base

/*
 * Mirrors SDL_Vertex: position, straight-alpha float colour, and texture coordinates.
 * Kept as eight flat Float32 fields so the layout matches the C struct exactly.
 */
@C
internal struct SdlVertex {
    var px: Float32 = 0.0
    var py: Float32 = 0.0
    var colR: Float32 = 0.0
    var colG: Float32 = 0.0
    var colB: Float32 = 0.0
    var colA: Float32 = 0.0
    var tu: Float32 = 0.0
    var tv: Float32 = 0.0
}

// P5：SDL 渲染后端已移除，几何批次只保留顶点数据类型供 lgpu 迁移使用。
