//
//  LiquidGlassSurface.swift
//  MDWriter
//
//  在 macOS 26+ 上启用系统原生 Liquid Glass API（.glassEffect / GlassEffectContainer），
//  在 macOS 14–15 上平滑回退至原生 Material 表面。
//

import SwiftUI

struct LiquidGlassSurfaceModifier<S: Shape>: ViewModifier {
    let shape: S
    let interactive: Bool
    let tint: Color?
    let fallbackMaterial: Material
    let fallbackTint: Color?
    let borderColor: Color
    let borderWidth: CGFloat
    let shadowColor: Color
    let shadowRadius: CGFloat
    let shadowY: CGFloat

    func body(content: Content) -> some View {
        if #available(macOS 26.0, *) {
            content.glassEffect(resolvedGlass, in: shape)
        } else {
            content
                .background {
                    ZStack {
                        shape.fill(fallbackMaterial)
                        if let fallbackTint {
                            shape.fill(fallbackTint)
                        }
                    }
                }
                .clipShape(shape)
                .overlay {
                    if borderWidth > 0 {
                        shape.stroke(borderColor, lineWidth: borderWidth)
                    }
                }
                .shadow(color: shadowColor, radius: shadowRadius, x: 0, y: shadowY)
        }
    }

    @available(macOS 26.0, *)
    private var resolvedGlass: Glass {
        var glass = Glass.regular
        if let tint {
            glass = glass.tint(tint)
        }
        if interactive {
            glass = glass.interactive()
        }
        return glass
    }
}

struct LiquidGlassContainer<Content: View>: View {
    let spacing: CGFloat?
    @ViewBuilder let content: () -> Content

    init(spacing: CGFloat? = nil, @ViewBuilder content: @escaping () -> Content) {
        self.spacing = spacing
        self.content = content
    }

    var body: some View {
        if #available(macOS 26.0, *) {
            GlassEffectContainer(spacing: spacing) {
                content()
            }
        } else {
            content()
        }
    }
}

extension View {
    func mdGlassSurface<S: Shape>(
        in shape: S,
        interactive: Bool = false,
        tint: Color? = nil,
        fallbackMaterial: Material = .ultraThinMaterial,
        fallbackTint: Color? = nil,
        borderColor: Color = Color.primary.opacity(0.12),
        borderWidth: CGFloat = 0.5,
        shadowColor: Color = Color.black.opacity(0.18),
        shadowRadius: CGFloat = 12,
        shadowY: CGFloat = 4
    ) -> some View {
        modifier(
            LiquidGlassSurfaceModifier(
                shape: shape,
                interactive: interactive,
                tint: tint,
                fallbackMaterial: fallbackMaterial,
                fallbackTint: fallbackTint,
                borderColor: borderColor,
                borderWidth: borderWidth,
                shadowColor: shadowColor,
                shadowRadius: shadowRadius,
                shadowY: shadowY
            )
        )
    }
}
