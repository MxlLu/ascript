import CoreGraphics
import Foundation
import UIKit
import Vision

/// 端侧全离线视觉引擎（纯 Apple 原生 Vision + CoreGraphics，零外部依赖）。
/// 支持：Apple Vision 离线中英文 OCR、二维码/条码识别、单点取色、多点找色/比色。
enum VisionEngine {

    // MARK: - Apple Vision 离线 OCR

    static func recognizeText(
        pngData: Data,
        keyword: String? = nil,
        region: CGRect? = nil,
        minConfidence: Float = 0.5
    ) -> [[String: Any]] {
        guard let uiImage = UIImage(data: pngData), let cgImage = uiImage.cgImage else {
            return []
        }

        let imgW = CGFloat(cgImage.width)
        let imgH = CGFloat(cgImage.height)
        let scale = max(UIScreen.main.scale, 1.0)

        var matches: [[String: Any]] = []
        let request = VNRecognizeTextRequest { req, _ in
            guard let observations = req.results as? [VNRecognizedTextObservation] else { return }
            for obs in observations {
                guard let candidate = obs.topCandidates(1).first else { continue }
                if candidate.confidence < minConfidence { continue }
                let text = candidate.string
                if let kw = keyword, !kw.isEmpty, !text.contains(kw) {
                    continue
                }

                // Vision 坐标系原点在左下角，转为标准左上角坐标系
                let box = obs.boundingBox
                let normX = box.origin.x
                let normY = 1.0 - box.origin.y - box.height
                let normW = box.width
                let normH = box.height

                let xPx = normX * imgW
                let yPx = normY * imgH
                let wPx = normW * imgW
                let hPx = normH * imgH
                let cxPx = xPx + wPx / 2.0
                let cyPx = yPx + hPx / 2.0

                matches.append([
                    "text": text,
                    "confidence": Double(candidate.confidence),
                    "frame_px": ["x": xPx, "y": yPx, "width": wPx, "height": hPx],
                    "center_px": ["x": cxPx, "y": cyPx],
                    "center": ["x": cxPx / scale, "y": cyPx / scale]
                ])
            }
        }

        request.recognitionLevel = .accurate
        request.usesLanguageCorrection = true
        request.recognitionLanguages = ["zh-Hans", "zh-Hant", "en-US"]
        if let r = region {
            // 传入左上角归一化区域，转为 Vision 左下角 ROI
            let visionRect = CGRect(
                x: max(0, min(1, r.origin.x)),
                y: max(0, min(1, 1.0 - r.origin.y - r.size.height)),
                width: max(0.01, min(1, r.size.width)),
                height: max(0.01, min(1, r.size.height))
            )
            request.regionOfInterest = visionRect
        }

        let handler = VNImageRequestHandler(cgImage: cgImage, options: [:])
        try? handler.perform([request])
        return matches
    }

    // MARK: - 原生二维码 / 条码识别

    static func detectBarcodes(pngData: Data) -> [[String: Any]] {
        guard let uiImage = UIImage(data: pngData), let cgImage = uiImage.cgImage else {
            return []
        }

        let imgW = CGFloat(cgImage.width)
        let imgH = CGFloat(cgImage.height)
        let scale = max(UIScreen.main.scale, 1.0)

        var results: [[String: Any]] = []
        let request = VNDetectBarcodesRequest { req, _ in
            guard let observations = req.results as? [VNBarcodeObservation] else { return }
            for obs in observations {
                let payload = obs.payloadStringValue ?? ""
                let box = obs.boundingBox
                let normX = box.origin.x
                let normY = 1.0 - box.origin.y - box.height
                let cxPx = (normX + box.width / 2.0) * imgW
                let cyPx = (normY + box.height / 2.0) * imgH

                results.append([
                    "payload": payload,
                    "symbology": obs.symbology.rawValue,
                    "confidence": Double(obs.confidence),
                    "center_px": ["x": cxPx, "y": cyPx],
                    "center": ["x": cxPx / scale, "y": cyPx / scale]
                ])
            }
        }

        let handler = VNImageRequestHandler(cgImage: cgImage, options: [:])
        try? handler.perform([request])
        return results
    }

    // MARK: - 像素取色与多点比色/找色

    private static func rgbaBuffer(from pngData: Data) -> (bytes: [UInt8], width: Int, height: Int)? {
        guard let uiImage = UIImage(data: pngData), let cgImage = uiImage.cgImage else {
            return nil
        }
        let width = cgImage.width
        let height = cgImage.height
        let bytesPerRow = width * 4
        var raw = [UInt8](repeating: 0, count: height * bytesPerRow)
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        let bitmapInfo = CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue

        let ok = raw.withUnsafeMutableBytes { ptr -> Bool in
            guard let base = ptr.baseAddress,
                  let ctx = CGContext(
                      data: base,
                      width: width,
                      height: height,
                      bitsPerComponent: 8,
                      bytesPerRow: bytesPerRow,
                      space: colorSpace,
                      bitmapInfo: bitmapInfo
                  )
            else { return false }
            ctx.draw(cgImage, in: CGRect(x: 0, y: 0, width: width, height: height))
            return true
        }
        return ok ? (raw, width, height) : nil
    }

    private static func parseHexColor(_ hex: String) -> (r: Int, g: Int, b: Int)? {
        let cleaned = hex.trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "#", with: "")
            .replacingOccurrences(of: "0x", with: "")
            .replacingOccurrences(of: "0X", with: "")
        guard cleaned.count == 6, let val = Int(cleaned, radix: 16) else { return nil }
        return ((val >> 16) & 0xFF, (val >> 8) & 0xFF, val & 0xFF)
    }

    private static func colorMatches(
        bytes: [UInt8],
        width: Int,
        height: Int,
        x: Int,
        y: Int,
        target: (r: Int, g: Int, b: Int),
        tolerance: Int
    ) -> Bool {
        guard x >= 0, y >= 0, x < width, y < height else { return false }
        let idx = (y * width + x) * 4
        let dr = abs(Int(bytes[idx]) - target.r)
        let dg = abs(Int(bytes[idx + 1]) - target.g)
        let db = abs(Int(bytes[idx + 2]) - target.b)
        return dr <= tolerance && dg <= tolerance && db <= tolerance
    }

    static func pickColor(pngData: Data, xPx: Int, yPx: Int) -> [String: Any]? {
        guard let buf = rgbaBuffer(from: pngData),
              xPx >= 0, yPx >= 0, xPx < buf.width, yPx < buf.height
        else { return nil }
        let idx = (yPx * buf.width + xPx) * 4
        let r = Int(buf.bytes[idx])
        let g = Int(buf.bytes[idx + 1])
        let b = Int(buf.bytes[idx + 2])
        let hex = String(format: "#%02X%02X%02X", r, g, b)
        let scale = max(UIScreen.main.scale, 1.0)
        return [
            "x_px": xPx,
            "y_px": yPx,
            "x_pt": Double(xPx) / Double(scale),
            "y_pt": Double(yPx) / Double(scale),
            "r": r,
            "g": g,
            "b": b,
            "hex": hex
        ]
    }

    /// 支持两种常用格式：
    /// 1) 绝对多点比色: "243,842,#040404|711,916,#6B6B6B"
    /// 2) 相对多点找色: "#FF3B30|10,0,#FFFFFF|-5,12,#000000"
    static func findColors(pngData: Data, pattern: String, tolerance: Int = 18) -> [String: Any]? {
        guard let buf = rgbaBuffer(from: pngData) else { return nil }
        let segments = pattern.split(separator: "|").map { String($0).trimmingCharacters(in: .whitespaces) }
        guard let first = segments.first, !first.isEmpty else { return nil }
        let scale = max(UIScreen.main.scale, 1.0)

        let firstParts = first.split(separator: ",").map { String($0).trimmingCharacters(in: .whitespaces) }

        // 模式 1：绝对坐标多点比色（第一段为 x,y,#RRGGBB）
        if firstParts.count == 3, let fx = Int(firstParts[0]), let fy = Int(firstParts[1]) {
            for seg in segments {
                let p = seg.split(separator: ",").map { String($0).trimmingCharacters(in: .whitespaces) }
                guard p.count == 3, let px = Int(p[0]), let py = Int(p[1]), let rgb = parseHexColor(p[2]) else {
                    return nil
                }
                if !colorMatches(bytes: buf.bytes, width: buf.width, height: buf.height, x: px, y: py, target: rgb, tolerance: tolerance) {
                    return nil
                }
            }
            return [
                "mode": "compare",
                "x_px": fx,
                "y_px": fy,
                "x_pt": Double(fx) / Double(scale),
                "y_pt": Double(fy) / Double(scale)
            ]
        }

        // 模式 2：相对偏移全屏多点找色（第一段为 #RRGGBB，后续为 dx,dy,#RRGGBB）
        guard let baseRGB = parseHexColor(first) else { return nil }
        var offsets: [(dx: Int, dy: Int, rgb: (r: Int, g: Int, b: Int))] = []
        for seg in segments.dropFirst() {
            let p = seg.split(separator: ",").map { String($0).trimmingCharacters(in: .whitespaces) }
            guard p.count == 3, let dx = Int(p[0]), let dy = Int(p[1]), let rgb = parseHexColor(p[2]) else { continue }
            offsets.append((dx, dy, rgb))
        }

        // 步长 2px 加速全屏扫描（~15ms）
        let step = 2
        for y in stride(from: 0, to: buf.height, by: step) {
            for x in stride(from: 0, to: buf.width, by: step) {
                if !colorMatches(bytes: buf.bytes, width: buf.width, height: buf.height, x: x, y: y, target: baseRGB, tolerance: tolerance) {
                    continue
                }
                var allOk = true
                for off in offsets {
                    if !colorMatches(bytes: buf.bytes, width: buf.width, height: buf.height, x: x + off.dx, y: y + off.dy, target: off.rgb, tolerance: tolerance) {
                        allOk = false
                        break
                    }
                }
                if allOk {
                    return [
                        "mode": "find",
                        "x_px": x,
                        "y_px": y,
                        "x_pt": Double(x) / Double(scale),
                        "y_pt": Double(y) / Double(scale)
                    ]
                }
            }
        }
        return nil
    }

    // MARK: - 轻量端侧模板找图（纯 CoreGraphics 下采样粗搜 + 精搜，零第三方依赖）

    static func findTemplate(pngData: Data, templatePath: String, confidence: Double = 0.8) -> [String: Any]? {
        guard let screenBuf = rgbaBuffer(from: pngData),
              let tplData = try? Data(contentsOf: URL(fileURLWithPath: templatePath)),
              let tplBuf = rgbaBuffer(from: tplData)
        else { return nil }

        let sw = screenBuf.width, sh = screenBuf.height
        let tw = tplBuf.width, th = tplBuf.height
        guard tw > 2, th > 2, tw <= sw, th <= sh else { return nil }

        // 采样点网格（最多取 64 个均匀样本点，确保全屏搜索在 ~40ms 内完成）
        let stepX = max(1, tw / 8)
        let stepY = max(1, th / 8)
        var samples: [(x: Int, y: Int, r: Int, g: Int, b: Int)] = []
        for ty in stride(from: 0, to: th, by: stepY) {
            for tx in stride(from: 0, to: tw, by: stepX) {
                let idx = (ty * tw + tx) * 4
                let a = tplBuf.bytes[idx + 3]
                if a < 128 { continue } // 跳过透明像素，天然支持 PNG 透明遮罩
                samples.append((tx, ty, Int(tplBuf.bytes[idx]), Int(tplBuf.bytes[idx + 1]), Int(tplBuf.bytes[idx + 2])))
            }
        }
        guard !samples.isEmpty else { return nil }

        var bestScore = 0.0
        var bestX = 0, bestY = 0
        let scanStep = 3

        for y in stride(from: 0, to: sh - th + 1, by: scanStep) {
            for x in stride(from: 0, to: sw - tw + 1, by: scanStep) {
                var diffSum = 0
                let maxDiff = Int((1.0 - confidence) * Double(samples.count * 765)) + 1
                var aborted = false
                for s in samples {
                    let sIdx = ((y + s.y) * sw + (x + s.x)) * 4
                    diffSum += abs(Int(screenBuf.bytes[sIdx]) - s.r)
                             + abs(Int(screenBuf.bytes[sIdx + 1]) - s.g)
                             + abs(Int(screenBuf.bytes[sIdx + 2]) - s.b)
                    if diffSum > maxDiff {
                        aborted = true
                        break
                    }
                }
                if !aborted {
                    let score = 1.0 - Double(diffSum) / Double(samples.count * 765)
                    if score > bestScore {
                        bestScore = score
                        bestX = x
                        bestY = y
                    }
                }
            }
        }

        guard bestScore >= confidence else { return nil }
        let cxPx = Double(bestX) + Double(tw) / 2.0
        let cyPx = Double(bestY) + Double(th) / 2.0
        let scale = max(Double(UIScreen.main.scale), 1.0)
        return [
            "x_px": cxPx,
            "y_px": cyPx,
            "x_pt": cxPx / scale,
            "y_pt": cyPx / scale,
            "confidence": bestScore
        ]
    }
}
