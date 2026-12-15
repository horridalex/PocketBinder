import BinderCore
import SwiftUI
import UIKit

// MARK: - 색

extension Color {
    /// 몬스터볼 빨강.
    static let pokeRed = Color(red: 0xE3 / 255, green: 0x35 / 255, blue: 0x0D / 255)
    static let pokeRedDeep = Color(red: 0xA8 / 255, green: 0x1C / 255, blue: 0x0A / 255)
    /// 몬스터볼 가운데 띠의 검정. 다크 모드에서는 밝은 회색입니다.
    static let pokeInk = Color(UIColor { $0.userInterfaceStyle == .dark ? UIColor(white: 0.85, alpha: 1) : UIColor(white: 0.12, alpha: 1) })
    /// 히든 미션의 금색.
    static let pokeGold = Color(red: 0xE0 / 255, green: 0x9B / 255, blue: 0x10 / 255)
    static let pokeGreen = Color(red: 0x22 / 255, green: 0xA0 / 255, blue: 0x5A / 255)
    /// 목록 바탕.
    static let pokeBackground = Color(UIColor { $0.userInterfaceStyle == .dark ? UIColor(white: 0.06, alpha: 1) : UIColor(red: 0.96, green: 0.95, blue: 0.94, alpha: 1) })
    /// 카드·행 바탕.
    static let pokeSurface = Color(UIColor { $0.userInterfaceStyle == .dark ? UIColor(white: 0.13, alpha: 1) : .white })

    static let pokeHeroGradient = LinearGradient(colors: [Color(red: 0xF2 / 255, green: 0x4E / 255, blue: 0x2A / 255), .pokeRed, .pokeRedDeep],
                                                 startPoint: .topLeading, endPoint: .bottomTrailing)
}

// MARK: - 몬스터볼

/// 몬스터볼 모양. `filled`이면 빨강·흰색, 아니면 회색 윤곽선입니다.
struct PokeBall: View {
    var filled: Bool
    var size: CGFloat = 28
    /// 윤곽선만 그릴 때 가운데 버튼을 칠할 바탕색.
    var background: Color = .pokeSurface

    var body: some View {
        let line = filled ? Color.pokeInk : Color.secondary.opacity(0.55)
        let width = max(1.5, size * 0.085)
        ZStack {
            Circle().fill(filled ? Color.white : background)
            if filled {
                Circle()
                    .fill(Color.pokeRed)
                    .mask(VStack(spacing: 0) { Rectangle(); Color.clear })
            }
            Rectangle()
                .fill(line)
                .frame(height: width)
            Circle()
                .fill(filled ? Color.white : background)
                .frame(width: size * 0.36, height: size * 0.36)
                .overlay(Circle().stroke(line, lineWidth: width))
            Circle().strokeBorder(line, lineWidth: width)
        }
        .frame(width: size, height: size)
        .clipShape(Circle())
    }
}

/// 영웅 카드 오른쪽 위에 깔리는 큰 몬스터볼 무늬.
struct PokeBallWatermark: View {
    var size: CGFloat = 160

    var body: some View {
        ZStack {
            Circle().strokeBorder(.white.opacity(0.16), lineWidth: size * 0.07)
            Rectangle().fill(.white.opacity(0.16)).frame(height: size * 0.07)
            Circle().fill(Color.pokeRed).frame(width: size * 0.4, height: size * 0.4)
            Circle().strokeBorder(.white.opacity(0.16), lineWidth: size * 0.07).frame(width: size * 0.4, height: size * 0.4)
        }
        .frame(width: size, height: size)
        .clipShape(Circle())
        .accessibilityHidden(true)
    }
}

// MARK: - 작은 부품

struct KindBadge: View {
    let kind: MissionKind

    var body: some View {
        Text(kind == .secret ? "히든" : "테마")
            .font(.caption2.weight(.heavy))
            .padding(.horizontal, 7)
            .padding(.vertical, 3)
            .foregroundStyle(kind == .secret ? Color.white : Color.pokeRed)
            .background(
                Capsule().fill(kind == .secret ? Color.pokeGold : Color.pokeRed.opacity(0.12))
            )
            .accessibilityLabel(kind.title)
    }
}

/// 둥근 흰 카드 바탕.
struct SurfaceCard<Content: View>: View {
    var padding: CGFloat = 14
    @ViewBuilder var content: Content

    var body: some View {
        content
            .padding(padding)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.pokeSurface, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            .shadow(color: .black.opacity(0.05), radius: 8, y: 2)
    }
}

/// 빨간 진행 막대.
struct PokeProgress: View {
    let value: Double
    var tint: Color = .pokeRed
    var track: Color = Color.secondary.opacity(0.15)
    var height: CGFloat = 8

    var body: some View {
        GeometryReader { proxy in
            ZStack(alignment: .leading) {
                Capsule().fill(track)
                Capsule().fill(tint).frame(width: max(value > 0 ? height : 0, proxy.size.width * min(max(value, 0), 1)))
            }
        }
        .frame(height: height)
        .accessibilityElement()
        .accessibilityValue("\(Int((value * 100).rounded()))%")
    }
}

// MARK: - 스낵바

/// 화면 아래에 잠깐 떴다 사라지는 알림. 되돌릴 수 있는 작업이면 ‘되돌리기’가 붙습니다.
struct SnackbarHost: View {
    @EnvironmentObject private var store: MissionStore
    var bottomPadding: CGFloat = 12

    var body: some View {
        VStack {
            Spacer()
            if let notice = store.notice {
                HStack(spacing: 12) {
                    Text(notice)
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(.white)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .fixedSize(horizontal: false, vertical: true)
                    if store.undoTitle != nil {
                        Button("되돌리기") {
                            Haptics.tap()
                            store.undoLast()
                        }
                        .font(.subheadline.weight(.bold))
                        .foregroundStyle(Color(red: 1, green: 0.8, blue: 0.3))
                    }
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 13)
                .background(Color(white: 0.13).opacity(0.96), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                .shadow(color: .black.opacity(0.25), radius: 12, y: 4)
                .padding(.horizontal, 16)
                .padding(.bottom, bottomPadding)
                .transition(.move(edge: .bottom).combined(with: .opacity))
                .onTapGesture { store.notice = nil }
                .task(id: notice) {
                    try? await Task.sleep(nanoseconds: (store.undoTitle == nil ? 3_500_000_000 : 5_000_000_000))
                    if store.notice == notice {
                        withAnimation(.easeInOut(duration: 0.25)) { store.notice = nil }
                    }
                }
            }
        }
        .animation(.spring(response: 0.35, dampingFraction: 0.85), value: store.notice)
    }
}

enum Haptics {
    static func tap() {
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
    }

    static func success() {
        UINotificationFeedbackGenerator().notificationOccurred(.success)
    }
}
