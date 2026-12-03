import SwiftUI
import AppKit

extension AIAssistantView {

    func mentionPanel(query: String) -> some View {
        // 实体行会占位置：照片候选收到 4 条，面板整体高度仍然可控。
        let candidates = store.aiMentionCandidates(query, limit: 4)
        let entities = store.aiMentionEntityCandidates(query, limit: query.isEmpty ? 3 : 4)
        let timecode = store.aiViewerTimecodeLabel
        return VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 5) {
                Image(systemName: "at")
                    .font(.system(size: 9, weight: .semibold))
                Text("指认给助手")
                    .font(.system(size: 10, weight: .semibold))
                Spacer(minLength: 0)
                Text("点一项插入")
                    .font(.system(size: 9))
                    .foregroundStyle(.tertiary)
            }
            .padding(.horizontal, 6)
            .padding(.top, 2)

            if query.isEmpty, let timecode {
                Button {
                    insertTimecodeMention()
                } label: {
                    HStack(spacing: 8) {
                        Image(systemName: "clock.badge.checkmark")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(Color.accentColor)
                            .frame(width: 24, height: 24)
                            .background(Color.accentColor.opacity(0.10), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                        VStack(alignment: .leading, spacing: 1) {
                            Text("当前视频 \(timecode)")
                                .font(.system(size: 11, weight: .medium))
                            Text("指认这个时间点，问「这里在讲什么」")
                                .font(.system(size: 9.5))
                                .foregroundStyle(.secondary)
                        }
                        Spacer(minLength: 0)
                    }
                    .padding(.horizontal, 6)
                    .padding(.vertical, 4)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }

            ForEach(candidates) { photo in
                Button {
                    insertMention(photo)
                } label: {
                    HStack(spacing: 8) {
                        PhotoThumbnailView(photo: photo, purpose: .cover(24))
                            .frame(width: 24, height: 24)
                            .clipShape(RoundedRectangle(cornerRadius: 5, style: .continuous))
                        VStack(alignment: .leading, spacing: 1) {
                            Text(photo.originalName)
                                .font(.system(size: 11, weight: .medium))
                                .lineLimit(1)
                            Text(photo.filename)
                                .font(.system(size: 9.5))
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }
                        Spacer(minLength: 4)
                        Text(photo.isVideo ? "视频" : "照片")
                            .font(.system(size: 9))
                            .foregroundStyle(.tertiary)
                    }
                    .padding(.horizontal, 6)
                    .padding(.vertical, 4)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }

            if !entities.isEmpty {
                if !candidates.isEmpty {
                    Divider()
                        .opacity(0.35)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                }
                ForEach(entities) { entity in
                    Button {
                        insertEntityMention(entity)
                    } label: {
                        entityRow(entity)
                    }
                    .buttonStyle(.plain)
                }
            }

            if candidates.isEmpty, entities.isEmpty, timecode == nil, !query.isEmpty {
                Text("没有匹配的照片或实体")
                    .font(.system(size: 10.5))
                    .foregroundStyle(.tertiary)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 5)
            }
        }
        .padding(.vertical, 4)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .stroke(Color.primary.opacity(0.10), lineWidth: 1)
        )
    }

    func entityRow(_ entity: AIMentionEntity) -> some View {
        HStack(spacing: 8) {
            Image(systemName: entity.kind.symbol)
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(Color.accentColor)
                .frame(width: 24, height: 24)
                .background(Color.accentColor.opacity(0.10),
                            in: RoundedRectangle(cornerRadius: 6, style: .continuous))
            VStack(alignment: .leading, spacing: 1) {
                Text(entity.title)
                    .font(.system(size: 11, weight: .medium))
                    .lineLimit(1)
                Text(entity.subtitle.isEmpty ? entity.kind.title : entity.subtitle)
                    .font(.system(size: 9.5))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Spacer(minLength: 4)
            Text(entity.kind.title)
                .font(.system(size: 9))
                .foregroundStyle(.tertiary)
        }
        .padding(.horizontal, 6)
        .padding(.vertical, 4)
        .contentShape(Rectangle())
    }

    var mentionChips: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                ForEach(store.aiMentionedPhotos) { photo in
                    HStack(spacing: 4) {
                        PhotoThumbnailView(photo: photo, purpose: .cover(18))
                            .frame(width: 18, height: 18)
                            .clipShape(RoundedRectangle(cornerRadius: 4, style: .continuous))
                        Text(photo.originalName)
                            .font(.system(size: 10, weight: .medium))
                            .lineLimit(1)
                        Button {
                            store.unpinAIMention(photo.id)
                        } label: {
                            Image(systemName: "xmark")
                                .font(.system(size: 7.5, weight: .bold))
                                .foregroundStyle(.secondary)
                        }
                        .buttonStyle(.plain)
                    }
                    .padding(.horizontal, 6)
                    .padding(.vertical, 3)
                    .background(Color.accentColor.opacity(0.10), in: Capsule())
                }

                if let pinned = store.aiMentionedTimecode {
                    HStack(spacing: 4) {
                        Image(systemName: "clock")
                            .font(.system(size: 8.5, weight: .semibold))
                        Text(LibraryStore.aiTimecodeText(pinned))
                            .font(.system(size: 10, weight: .medium, design: .monospaced))
                        Button {
                            store.unpinAIMentionTimecode()
                        } label: {
                            Image(systemName: "xmark")
                                .font(.system(size: 7.5, weight: .bold))
                                .foregroundStyle(.secondary)
                        }
                        .buttonStyle(.plain)
                    }
                    .padding(.horizontal, 6)
                    .padding(.vertical, 3)
                    .foregroundStyle(Color.orange)
                    .background(Color.orange.opacity(0.12), in: Capsule())
                } else if let label = store.aiViewerTimecodeLabel {
                    Button {
                        if let seconds = store.aiViewerTimecode {
                            store.pinAIMentionTimecode(seconds)
                        }
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: "clock.badge.checkmark")
                                .font(.system(size: 8.5, weight: .semibold))
                            Text("指认当前 \(label)")
                                .font(.system(size: 10, weight: .medium))
                        }
                        .padding(.horizontal, 7)
                        .padding(.vertical, 3)
                        .background(Color.primary.opacity(0.06), in: Capsule())
                    }
                    .buttonStyle(.plain)
                    .help("把视频当前时间点指认给助手")
                }

                ForEach(store.aiMentionedEntities) { entity in
                    HStack(spacing: 4) {
                        Image(systemName: entity.kind.symbol)
                            .font(.system(size: 8.5, weight: .semibold))
                        Text(entity.chipTitle)
                            .font(.system(size: 10, weight: .medium))
                            .lineLimit(1)
                        Button {
                            store.unpinAIMentionEntity(entity.id)
                        } label: {
                            Image(systemName: "xmark")
                                .font(.system(size: 7.5, weight: .bold))
                                .foregroundStyle(.secondary)
                        }
                        .buttonStyle(.plain)
                    }
                    .padding(.horizontal, 6)
                    .padding(.vertical, 3)
                    .background(Color.accentColor.opacity(0.10), in: Capsule())
                    .help(entity.ref)
                }
            }
            .padding(.vertical, 1)
        }
    }
}
