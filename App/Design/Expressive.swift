import SwiftUI

// Expressive motion for rare moments: the introduction and success states.
// Everyday screens keep the quiet tokens in Theme. Every effect here has a Reduce Motion
// fallback at its call site, and none carries information that isn't also stated in text.

// MARK: Text

/// Reveals text glyph by glyph. Each glyph rises 14 pt and sharpens from a 6 pt blur.
/// `reversed` unfolds from the trailing edge, as if the text grew out of what follows it.
nonisolated struct GlyphReveal: TextRenderer, Animatable {
  var progress: Double
  var reversed = false
  var animatableData: Double {
    get { progress }
    set { progress = newValue }
  }

  func draw(layout: Text.Layout, in context: inout GraphicsContext) {
    var slices = [Text.Layout.RunSlice]()
    for line in layout { for run in line { for slice in run { slices.append(slice) } } }
    let n = max(1, slices.count)
    for (i, slice) in slices.enumerated() {
      let order = reversed ? n - 1 - i : i
      let start = Double(order) / Double(n) * 0.55
      let p = min(1, max(0, (progress - start) / 0.45))
      let eased = 1 - pow(1 - p, 3)
      var c = context
      c.opacity = eased
      if eased < 1 { c.addFilter(.blur(radius: (1 - eased) * 6)) }
      c.translateBy(x: 0, y: (1 - eased) * 14)
      c.draw(slice)
    }
  }
}

/// Words that wrap like text but stay separate views, so each can animate on its own without
/// reflowing the paragraph.
struct Flow: Layout {
  var spacing: CGFloat = 5
  var lineSpacing: CGFloat = 4

  func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
    let width = proposal.width ?? .infinity
    var x: CGFloat = 0
    var y: CGFloat = 0
    var line: CGFloat = 0
    var widest: CGFloat = 0
    for s in subviews {
      let size = s.sizeThatFits(.unspecified)
      if x > 0 && x + size.width > width {
        x = 0
        y += line + lineSpacing
        line = 0
      }
      x += size.width + spacing
      widest = max(widest, x - spacing)
      line = max(line, size.height)
    }
    return CGSize(width: proposal.width ?? widest, height: y + line)
  }

  func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
    var x = bounds.minX
    var y = bounds.minY
    var line: CGFloat = 0
    for s in subviews {
      let size = s.sizeThatFits(.unspecified)
      if x > bounds.minX && x + size.width > bounds.maxX {
        x = bounds.minX
        y += line + lineSpacing
        line = 0
      }
      s.place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(size))
      x += size.width + spacing
      line = max(line, size.height)
    }
  }
}

extension View {
  /// One word arriving: opacity, a 6 pt rise and a 5 pt blur. Space is reserved while hidden.
  func arriving(_ shown: Bool, reduce: Bool) -> some View {
    opacity(shown ? 1 : 0)
      .offset(y: shown || reduce ? 0 : 6)
      .blur(radius: shown || reduce ? 0 : 5)
  }
}

// MARK: Shapes in motion

/// Rings that spread from a point and fade, for an impact or a heartbeat. Hidden at rest.
struct Ripple: View {
  var trigger: Int
  var color: Color = Palette.ember
  var count = 3
  var reach: CGFloat = 7

  private struct Value {
    var scale: CGFloat = 1
    var opacity: Double = 0
  }

  var body: some View {
    ZStack {
      ForEach(0..<count, id: \.self) { i in
        Circle()
          .stroke(color, lineWidth: 1.5)
          .keyframeAnimator(initialValue: Value(), trigger: trigger) { content, v in
            content.scaleEffect(v.scale).opacity(v.opacity)
          } keyframes: { _ in
            let delay = Double(i) * 0.13
            KeyframeTrack(\.scale) {
              LinearKeyframe(1, duration: delay)
              CubicKeyframe(reach, duration: 1.1)
            }
            KeyframeTrack(\.opacity) {
              LinearKeyframe(0, duration: delay)
              LinearKeyframe(0.7 - Double(i) * 0.15, duration: 0.05)
              CubicKeyframe(0, duration: 1.05)
            }
          }
      }
    }
    .allowsHitTesting(false)
    .accessibilityHidden(true)
  }
}

/// A one-second spray of dots in the brand colors, falling slightly, for a success moment.
struct Burst: View {
  var trigger: Int
  var reach: CGFloat = 1
  @State private var start: Date?

  var body: some View {
    let ember = Palette.ember
    let ink = Palette.ink
    let began = start
    TimelineView(.animation(paused: began == nil)) { timeline in
      Canvas { ctx, size in
        guard let began else { return }
        let t = timeline.date.timeIntervalSince(began)
        guard t < 1 else { return }
        let p = 1 - pow(1 - t, 3)
        let center = CGPoint(x: size.width / 2, y: size.height / 2)
        for i in 0..<24 {
          let angle = Double(i) / 24 * .pi * 2 + Double(i % 3) * 0.23
          let distance = (46 + Double((i * 37) % 64)) * p * reach
          let r = (i % 4 == 0 ? 4.0 : 2.5) * (1 - t * 0.6)
          let point = CGPoint(
            x: center.x + cos(angle) * distance,
            y: center.y + sin(angle) * distance + 40 * t * t)
          ctx.opacity = 1 - t
          ctx.fill(
            Circle().path(in: CGRect(x: point.x - r, y: point.y - r, width: r * 2, height: r * 2)),
            with: .color(i % 3 == 0 ? ink : ember))
        }
      }
    }
    .allowsHitTesting(false)
    .accessibilityHidden(true)
    .onChange(of: trigger) { _, _ in
      start = .now
      Task {
        try? await Task.sleep(for: .seconds(1.1))
        start = nil
      }
    }
  }
}

/// Bars that move like speech. Flat and still when inactive.
struct Waveform: View {
  var active: Bool
  var bars = 32
  var height: CGFloat = 46

  var body: some View {
    TimelineView(.animation(paused: !active)) { timeline in
      let t = timeline.date.timeIntervalSinceReferenceDate
      HStack(alignment: .center, spacing: 3) {
        ForEach(0..<bars, id: \.self) { i in
          let x = Double(i)
          let envelope = sin(x / Double(bars - 1) * .pi)
          let v = active ? abs(sin(t * 5.1 + x * 0.55) * 0.6 + sin(t * 2.3 + x * 1.3) * 0.4) : 0
          Capsule().fill(Palette.ember)
            .frame(width: 3, height: 4 + (height - 8) * envelope * v)
        }
      }
      .frame(height: height)
    }
    .animation(.easeOut(duration: 0.3), value: active)
    .accessibilityHidden(true)
  }
}

/// A check that draws itself.
nonisolated struct DrawnCheck: Shape {
  var progress: CGFloat
  var animatableData: CGFloat {
    get { progress }
    set { progress = newValue }
  }
  func path(in rect: CGRect) -> Path {
    var p = Path()
    p.move(to: CGPoint(x: rect.minX, y: rect.midY + rect.height * 0.02))
    p.addLine(to: CGPoint(x: rect.minX + rect.width * 0.36, y: rect.maxY - rect.height * 0.12))
    p.addLine(to: CGPoint(x: rect.maxX, y: rect.minY + rect.height * 0.1))
    return p.trimmedPath(from: 0, to: progress)
  }
}

// MARK: Transitions

/// Full-page step change: the old page leaves toward where it came from, the new one arrives
/// from the direction of travel, both softened by blur.
struct StepSlide: Transition {
  var direction: CGFloat

  func body(content: Content, phase: TransitionPhase) -> some View {
    content
      .opacity(phase.isIdentity ? 1 : 0)
      .offset(x: phase == .willAppear ? 56 * direction : phase == .didDisappear ? -56 * direction : 0)
      .blur(radius: phase.isIdentity ? 0 : 10)
      .scaleEffect(phase.isIdentity ? 1 : 0.98)
  }
}

extension View {
  /// Cuts a growing circular hole through this view, revealing what's underneath.
  func hole(diameter: CGFloat, at point: CGPoint) -> some View {
    mask {
      Rectangle()
        .ignoresSafeArea()
        .overlay {
          Circle()
            .frame(width: diameter, height: diameter)
            .position(point)
            .blendMode(.destinationOut)
        }
        .compositingGroup()
    }
  }
}
