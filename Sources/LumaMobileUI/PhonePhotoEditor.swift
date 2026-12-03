#if os(iOS)
import CoreImage
import CoreImage.CIFilterBuiltins
import LumaDomain
import LumaMobileKit
import Photos
import SwiftUI
import UIKit

/// 本机照片的轻编辑：裁剪 / 滤镜 / 亮度。
/// 改完只「另存为新副本」，原图一个像素都不动。
struct PhonePhotoEditor: View {
    let asset: MobileLocalAsset

    @Environment(\.dismiss) private var dismiss
    @Environment(\.phoneTheme) private var theme

    @State private var source: CIImage?
    @State private var preview: UIImage?
    @State private var loadFailed = false
    @State private var tool: Tool = .filter
    @State private var aspect: CropAspect = .original
    @State private var preset: FilterPreset = .clear
    @State private var intensity: Double = 0.7
    @State private var exposure: Double = 0
    @State private var contrast: Double = 1
    @State private var saturation: Double = 1
    @State private var saving = false
    @State private var note: String?

    private let context = CIContext(options: [.useSoftwareRenderer: false])

    enum Tool: String, CaseIterable, Identifiable {
        case crop, filter, light
        var id: String { rawValue }
        var label: String {
            switch self {
            case .crop: return "裁剪"
            case .filter: return "滤镜"
            case .light: return "亮度"
            }
        }
    }

    enum CropAspect: String, CaseIterable, Identifiable {
        case original, square, fourThree, sixteenNine
        var id: String { rawValue }
        var label: String {
            switch self {
            case .original: return "原始"
            case .square: return "1:1"
            case .fourThree: return "4:3"
            case .sixteenNine: return "16:9"
            }
        }
        var ratio: CGFloat? {
            switch self {
            case .original: return nil
            case .square: return 1
            case .fourThree: return 4.0 / 3.0
            case .sixteenNine: return 16.0 / 9.0
            }
        }
    }

    enum FilterPreset: String, CaseIterable, Identifiable {
        case none, clear, warm, cool, mono, film
        var id: String { rawValue }
        var label: String {
            switch self {
            case .none: return "原图"
            case .clear: return "清透"
            case .warm: return "暖调"
            case .cool: return "冷调"
            case .mono: return "黑白"
            case .film: return "胶片"
            }
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            topBar
            canvas
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            controls
        }
        .background(Color(red: 0.055, green: 0.059, blue: 0.071).ignoresSafeArea())
        .task {
            await load()
            #if DEBUG
            // 冒烟：SIMCTL_CHILD_LUMA_DEV_EDIT_SAVE=1 直接走一遍「裁剪 + 滤镜 + 另存副本」。
            if ProcessInfo.processInfo.environment["LUMA_DEV_EDIT_SAVE"] == "1", source != nil {
                aspect = .square
                preset = .warm
                try? await Task.sleep(for: .milliseconds(600))
                await save()
            }
            #endif
        }
    }

    // MARK: - 顶栏

    private var topBar: some View {
        HStack {
            Button("取消") { dismiss() }
                .font(.system(size: 14))
                .foregroundStyle(.white.opacity(0.72))
            Spacer()
            VStack(spacing: 2) {
                Text("编辑")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(.white)
                Text("另存为新副本")
                    .font(.system(size: 9.5))
                    .foregroundStyle(.white.opacity(0.45))
            }
            Spacer()
            Button {
                Task { await save() }
            } label: {
                if saving {
                    ProgressView().controlSize(.small).tint(.white)
                } else {
                    Text("保存")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(source == nil ? .white.opacity(0.35) : Color(red: 0.85, green: 0.63, blue: 0.29))
                }
            }
            .disabled(source == nil || saving)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
    }

    // MARK: - 画布

    private var canvas: some View {
        ZStack {
            if let preview {
                Image(uiImage: preview)
                    .resizable()
                    .scaledToFit()
                    .padding(.horizontal, 14)
            } else if loadFailed {
                VStack(spacing: 8) {
                    Image(systemName: "photo").font(.system(size: 30))
                    Text("这张照片读不出来").font(.system(size: 12))
                }
                .foregroundStyle(.white.opacity(0.45))
            } else {
                ProgressView().tint(.white)
            }
        }
        .overlay(alignment: .bottom) {
            if let note {
                Text(note)
                    .font(.system(size: 11))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 7)
                    .background(.black.opacity(0.6), in: Capsule())
                    .padding(.bottom, 10)
            }
        }
    }

    // MARK: - 控制区

    private var controls: some View {
        VStack(spacing: 14) {
            Picker("工具", selection: $tool) {
                ForEach(Tool.allCases) { item in
                    Text(item.label).tag(item)
                }
            }
            .pickerStyle(.segmented)

            Group {
                switch tool {
                case .crop: cropControls
                case .filter: filterControls
                case .light: lightControls
                }
            }
            .frame(height: 78)
        }
        .padding(.horizontal, 16)
        .padding(.top, 14)
        .padding(.bottom, 24)
        .background(Color(red: 0.086, green: 0.09, blue: 0.106).ignoresSafeArea(edges: .bottom))
    }

    private var cropControls: some View {
        HStack(spacing: 8) {
            ForEach(CropAspect.allCases) { item in
                let active = item == aspect
                Button {
                    aspect = item
                    refreshPreview()
                } label: {
                    Text(item.label)
                        .font(.system(size: 12, weight: active ? .semibold : .regular))
                        .foregroundStyle(active ? .black : .white.opacity(0.72))
                        .frame(maxWidth: .infinity)
                        .frame(height: 32)
                        .background(active ? Color(red: 0.85, green: 0.63, blue: 0.29) : Color.white.opacity(0.08),
                                    in: Capsule())
                }
                .buttonStyle(.plain)
            }
        }
        .frame(maxHeight: .infinity, alignment: .top)
        .padding(.top, 4)
    }

    private var filterControls: some View {
        VStack(spacing: 10) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(FilterPreset.allCases) { item in
                        let active = item == preset
                        Button {
                            preset = item
                            refreshPreview()
                        } label: {
                            Text(item.label)
                                .font(.system(size: 12, weight: active ? .semibold : .regular))
                                .foregroundStyle(active ? .black : .white.opacity(0.72))
                                .padding(.horizontal, 13)
                                .frame(height: 30)
                                .background(active ? Color(red: 0.85, green: 0.63, blue: 0.29) : Color.white.opacity(0.08),
                                            in: Capsule())
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
            slider("强度", value: $intensity, range: 0...1)
        }
    }

    private var lightControls: some View {
        VStack(spacing: 6) {
            slider("曝光", value: $exposure, range: -1...1)
            slider("对比", value: $contrast, range: 0.6...1.6)
            slider("饱和", value: $saturation, range: 0...1.8)
        }
    }

    private func slider(_ title: String, value: Binding<Double>, range: ClosedRange<Double>) -> some View {
        HStack(spacing: 10) {
            Text(title)
                .font(.system(size: 10.5))
                .foregroundStyle(.white.opacity(0.5))
                .frame(width: 30, alignment: .leading)
            Slider(value: value, in: range)
                .tint(Color(red: 0.85, green: 0.63, blue: 0.29))
                .onChange(of: value.wrappedValue) { _, _ in refreshPreview() }
        }
    }

    // MARK: - 读取与渲染

    private func load() async {
        guard let full = await MobileLocalLibrary.shared.fullImage(for: asset),
              let ci = CIImage(image: full) else {
            loadFailed = true
            return
        }
        source = ci
        refreshPreview()
    }

    private func refreshPreview() {
        guard let source else { return }
        // 预览用长边 1400，够看清又不会卡。
        let ci = apply(to: source)
        guard let cg = context.createCGImage(ci, from: ci.extent) else { return }
        preview = UIImage(cgImage: cg)
    }

    /// 裁剪 → 滤镜 → 亮度，顺序固定；调色都叠在裁剪后的画面上。
    private func apply(to image: CIImage) -> CIImage {
        var result = cropped(image)
        result = filtered(result)
        return lit(result)
    }

    private func cropped(_ image: CIImage) -> CIImage {
        guard let ratio = aspect.ratio else { return image }
        let size = image.extent.size
        guard size.width > 0, size.height > 0 else { return image }
        var width = size.width
        var height = size.height
        if size.width / size.height > ratio {
            width = size.height * ratio
        } else {
            height = size.width / ratio
        }
        let rect = CGRect(x: image.extent.midX - width / 2,
                          y: image.extent.midY - height / 2,
                          width: width,
                          height: height)
        return image.cropped(to: rect)
    }

    private func filtered(_ image: CIImage) -> CIImage {
        let amount = Float(intensity)
        switch preset {
        case .none:
            return image
        case .clear:
            let vibrance = CIFilter.vibrance()
            vibrance.inputImage = image
            vibrance.amount = 0.4 * amount
            return vibrance.outputImage ?? image
        case .warm, .cool:
            let temperature = CIFilter.temperatureAndTint()
            temperature.inputImage = image
            temperature.neutral = CIVector(x: 6500, y: 0)
            let shift = preset == .warm ? 2400.0 : -2400.0
            temperature.targetNeutral = CIVector(x: 6500 + shift * intensity, y: 0)
            return temperature.outputImage ?? image
        case .mono, .film:
            let effect = preset == .mono ? CIFilter.photoEffectMono() : CIFilter.photoEffectTransfer()
            effect.inputImage = image
            guard let styled = effect.outputImage else { return image }
            let dissolve = CIFilter.dissolveTransition()
            dissolve.inputImage = styled
            dissolve.targetImage = image
            dissolve.time = amount
            return dissolve.outputImage ?? styled
        }
    }

    private func lit(_ image: CIImage) -> CIImage {
        var result = image
        if exposure != 0 {
            let adjust = CIFilter.exposureAdjust()
            adjust.inputImage = result
            adjust.ev = Float(exposure)
            result = adjust.outputImage ?? result
        }
        if contrast != 1 || saturation != 1 {
            let controls = CIFilter.colorControls()
            controls.inputImage = result
            controls.contrast = Float(contrast)
            controls.saturation = Float(saturation)
            result = controls.outputImage ?? result
        }
        return result
    }

    // MARK: - 保存新副本

    private func save() async {
        guard !saving else { return }
        saving = true
        note = nil
        defer { saving = false }
        guard let full = await MobileLocalLibrary.shared.fullImage(for: asset),
              let ci = CIImage(image: full) else {
            note = "读不出原图，暂时存不了"
            return
        }
        let output = apply(to: ci)
        guard let cg = context.createCGImage(output, from: output.extent) else {
            note = "渲染失败，换一张再试"
            return
        }
        let rendered = UIImage(cgImage: cg, scale: full.scale, orientation: .up)
        guard let data = rendered.jpegData(compressionQuality: 0.95) else {
            note = "导出 JPEG 失败"
            return
        }
        do {
            try await PHPhotoLibrary.shared().performChanges {
                let request = PHAssetCreationRequest.forAsset()
                request.addResource(with: .photo, data: data, options: nil)
            }
            MobileLocalLibrary.shared.reload()
            note = "已另存为新副本"
            try? await Task.sleep(for: .milliseconds(600))
            dismiss()
        } catch {
            note = "保存失败：\(error.localizedDescription)"
        }
    }
}
#endif