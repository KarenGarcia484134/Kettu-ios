import Foundation
import Testing

@testable import KettuKit

@Suite struct DustSimulationTests {
  /// 构造单色预乘 BGRA32 块，用于验证去背与粒子采样。
  private static func solidPiece(
    width: Int,
    height: Int,
    scale: Double = 2.0,
    originX: Double = 0,
    originY: Double = 0,
    r: UInt8,
    g: UInt8,
    b: UInt8,
    a: UInt8 = 255,
    background: DustRGBA
  ) -> DustPieceSource {
    let pr = UInt8((UInt32(r) * UInt32(a) + 127) / 255)
    let pg = UInt8((UInt32(g) * UInt32(a) + 127) / 255)
    let pb = UInt8((UInt32(b) * UInt32(a) + 127) / 255)
    var bytes = [UInt8](repeating: 0, count: width * height * 4)
    for i in 0..<(width * height) {
      let o = i * 4
      bytes[o] = pb
      bytes[o + 1] = pg
      bytes[o + 2] = pr
      bytes[o + 3] = a
    }
    return DustPieceSource(
      originX: originX,
      originY: originY,
      widthPt: Double(width) / scale,
      heightPt: Double(height) / scale,
      pixelWidth: width,
      pixelHeight: height,
      bytesPerRow: width * 4,
      bgraBytes: bytes,
      background: background
    )
  }

  @Test func unblendSkipsBackgroundAndTransparentPixels() {
    let white = DustRGBA(r: 255, g: 255, b: 255)
    let dark = DustRGBA(r: 0x14, g: 0x14, b: 0x16)

    // 完全透明像素直接忽略。
    #expect(DustSimulation.unblendPremultipliedBGRA(pb: 0, pg: 0, pr: 0, pa: 0, background: white) == nil)
    // 与浅色底完全同色的白块忽略，不产生无意义白斑。
    #expect(DustSimulation.unblendPremultipliedBGRA(pb: 255, pg: 255, pr: 255, pa: 255, background: white) == nil)
    // 与深色底完全同色的暗块忽略。
    #expect(DustSimulation.unblendPremultipliedBGRA(pb: 0x16, pg: 0x14, pr: 0x14, pa: 255, background: dark) == nil)
  }

  @Test func unblendPreservesVisualColorOverLightAndDarkGrounds() throws {
    // 浅色白底上的狐狸橙（#F2581B）经去背再复合回白底应与原色偏差 <= 1。
    let white = DustRGBA(r: 255, g: 255, b: 255)
    let orange = try #require(
      DustSimulation.unblendPremultipliedBGRA(pb: 0x1B, pg: 0x58, pr: 0xF2, pa: 255, background: white)
    )
    let alpha = Double(orange.a) / 255.0
    let reconR = Double(orange.r) * alpha + 255.0 * (1.0 - alpha)
    let reconG = Double(orange.g) * alpha + 255.0 * (1.0 - alpha)
    let reconB = Double(orange.b) * alpha + 255.0 * (1.0 - alpha)
    #expect(abs(reconR - 0xF2) <= 1.5)
    #expect(abs(reconG - 0x58) <= 1.5)
    #expect(abs(reconB - 0x1B) <= 1.5)

    // 深色底（#141416）上的浅白字（#E9E9EA）同样无损还原。
    let dark = DustRGBA(r: 0x14, g: 0x14, b: 0x16)
    let ink = try #require(
      DustSimulation.unblendPremultipliedBGRA(pb: 0xEA, pg: 0xE9, pr: 0xE9, pa: 255, background: dark)
    )
    let darkAlpha = Double(ink.a) / 255.0
    let darkR = Double(ink.r) * darkAlpha + Double(dark.r) * (1.0 - darkAlpha)
    let darkG = Double(ink.g) * darkAlpha + Double(dark.g) * (1.0 - darkAlpha)
    let darkB = Double(ink.b) * darkAlpha + Double(dark.b) * (1.0 - darkAlpha)
    #expect(abs(darkR - 0xE9) <= 1.5)
    #expect(abs(darkG - 0xE9) <= 1.5)
    #expect(abs(darkB - 0xEA) <= 1.5)
  }

  @Test func particlesSweepRightwardDriftUpRightAndFadeOut() throws {
    let white = DustRGBA(r: 255, g: 255, b: 255)
    let piece = Self.solidPiece(
      width: 24,
      height: 12,
      scale: 2.0,
      originX: 10,
      originY: 64,
      r: 0x1F,
      g: 0x1F,
      b: 0x1F,
      background: white
    )
    let sim = try #require(DustSimulation(pieces: [piece], renderScale: 2.0, seed: 42))
    #expect(sim.count == 24 * 12)
    #expect(sim.pieceSweepMs > 0)
    #expect(sim.pieceSweepMs <= DustSimulation.sweepMs + DustSimulation.jitterMs)

    let canvasW = 240
    let canvasH = 200
    var buffer = [UInt32](repeating: 0, count: canvasW * canvasH)

    // 第 0 帧全部像素留在原位。
    let alive0 = buffer.withUnsafeMutableBufferPointer { ptr in
      sim.render(at: 0, into: ptr.baseAddress!, width: canvasW, height: canvasH)
    }
    #expect(alive0)
    let nonZero0 = buffer.count { $0 != 0 }
    #expect(nonZero0 > 0)

    // 清扫完成后粒子整体向右上漂移（质心 X 增大、Y 减小）。
    let aliveMid = buffer.withUnsafeMutableBufferPointer { ptr in
      sim.render(at: sim.pieceSweepMs + 120, into: ptr.baseAddress!, width: canvasW, height: canvasH)
    }
    #expect(aliveMid)
    var sumX = 0.0
    var sumY = 0.0
    var hits = 0
    for y in 0..<canvasH {
      for x in 0..<canvasW where buffer[y * canvasW + x] != 0 {
        sumX += Double(x)
        sumY += Double(y)
        hits += 1
      }
    }
    #expect(hits > 0)
    let initialCenterX = (10.0 + 6.0) * 2.0
    let initialCenterY = (64.0 + 3.0) * 2.0
    #expect(sumX / Double(hits) > initialCenterX)
    #expect(sumY / Double(hits) < initialCenterY)

    // 超过总寿命后全部消散归零。
    let aliveEnd = buffer.withUnsafeMutableBufferPointer { ptr in
      sim.render(at: sim.totalDurationMs + 50, into: ptr.baseAddress!, width: canvasW, height: canvasH)
    }
    #expect(!aliveEnd)
    #expect(buffer.allSatisfy { $0 == 0 })
  }

  @Test func stoppingPieceClearsItsParticlesImmediately() throws {
    let white = DustRGBA(r: 255, g: 255, b: 255)
    let piece = Self.solidPiece(width: 10, height: 10, originX: 4, originY: 64, r: 0, g: 0, b: 0, background: white)
    var sim = try #require(DustSimulation(pieces: [piece], renderScale: 2.0, seed: 7))
    sim.stop(piece: 0)
    #expect(sim.isEmpty)

    var buffer = [UInt32](repeating: 0xFFFF_FFFF, count: 64 * 64)
    let active = buffer.withUnsafeMutableBufferPointer { ptr in
      sim.render(at: 10, into: ptr.baseAddress!, width: 64, height: 64)
    }
    #expect(!active)
    #expect(buffer.allSatisfy { $0 == 0 })
  }

  @Test func largePieceRaisesStepToKeepParticleBudgetBounded() throws {
    let white = DustRGBA(r: 255, g: 255, b: 255)
    // 构造满前景大图（600x160 = 96,000 像素），应自动调高 step 将粒子数控制在上限以内。
    let bigPiece = Self.solidPiece(
      width: 600,
      height: 160,
      scale: 2.0,
      originX: 0,
      originY: 64,
      r: 0x20,
      g: 0x20,
      b: 0x20,
      background: white
    )
    let sim = try #require(DustSimulation(pieces: [bigPiece], renderScale: 2.0, seed: 99))
    #expect(sim.step >= 2)
    #expect(sim.count <= DustSimulation.maxParticles)
  }
}
