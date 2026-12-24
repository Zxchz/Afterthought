import SwiftUI

// Afterthought design system.
// One canvas, one ink, one ember accent. Hierarchy comes from type weight, spacing and
// tone, not containers. Every screen draws from these tokens; no screen picks its own values.

enum Appearance: String, CaseIterable, Identifiable {
  case system, light, dark
  var id: String { rawValue }
  /// Nil follows the iPhone's setting.
  var scheme: ColorScheme? {
    switch self {
    case .system: nil
    case .light: .light
    case .dark: .dark
    }
  }
  var label: String {
    switch self {
    case .system: "Automatic"
    case .light: "Light"
    case .dark: "Dark"
    }
  }
}

nonisolated extension Color {
  fileprivate init(dark: UInt32, light: UInt32) {
    self.init(
      uiColor: UIColor { @Sendable t in
        let v = t.userInterfaceStyle == .light ? light : dark
        return UIColor(
          red: CGFloat((v >> 16) & 0xFF) / 255, green: CGFloat((v >> 8) & 0xFF) / 255,
          blue: CGFloat(v & 0xFF) / 255, alpha: 1)
      })
  }
  fileprivate init(darkAlpha: Double, lightAlpha: Double, white: Bool = true) {
    self.init(
      uiColor: UIColor { @Sendable t in
        t.userInterfaceStyle == .light
          ? UIColor(white: 0, alpha: lightAlpha) : UIColor(white: 1, alpha: darkAlpha)
      })
  }
}

enum Palette {
  /// The page. Near black with a hint of blue in dark; paper in light.
  static let canvas = Color(dark: 0x050608, light: 0xFAFBFD)
  /// Raised controls: the composer, your messages, sheets.
  static let raised = Color(dark: 0x14161B, light: 0xEEF1F6)
  /// Pressed or selected fills.
  static let fill = Color(dark: 0x23262E, light: 0xE4E8EF)
  static let hairline = Color(darkAlpha: 0.09, lightAlpha: 0.09)
  static let ink = Color(dark: 0xF4F6FA, light: 0x161616)
  static let secondary = Color(dark: 0xB1B6C2, light: 0x505968)
  static let tertiary = Color(dark: 0x9299A8, light: 0x606B7B)
  /// Memo and recording. Used sparingly: the mark, the record control, live state.
  static let ember = Color(dark: 0x81A8FF, light: 0x255ADB)
  static let positive = Color(dark: 0x5CC98F, light: 0x147248)
  static let caution = Color(dark: 0xE8B04A, light: 0x885000)
  static let critical = Color(dark: 0xFF6464, light: 0xC92A2A)
}

enum Space {
  static let xxs: CGFloat = 4
  static let xs: CGFloat = 8
  static let s: CGFloat = 12
  static let m: CGFloat = 16
  static let l: CGFloat = 20
  static let xl: CGFloat = 28
  static let xxl: CGFloat = 44
  /// Horizontal page margin.
  static let page: CGFloat = 20
}

enum Radius {
  static let control: CGFloat = 12
  static let block: CGFloat = 16
  /// The composer: block radius plus its 6 pt inset, so the send button nests concentrically.
  static let composer: CGFloat = 24
}

enum Typeface {
  static let greeting = Font.system(.title2, design: .default, weight: .semibold)
  static let title = Font.system(.title3, weight: .semibold)
  static let headline = Font.system(.body, weight: .semibold)
  static let body = Font.body
  static let callout = Font.subheadline
  static let meta = Font.footnote
  static let label = Font.footnote.weight(.medium)
  static let mono = Font.footnote.monospacedDigit()
  static let caption = Font.caption
}

enum Motion {
  /// Small swaps: icons, toggles, status.
  static let snap = Animation.spring(duration: 0.2, bounce: 0)
  /// Things that move: panels, expanding sections, rows closing a gap.
  static let panel = Animation.spring(duration: 0.35, bounce: 0)
  /// Content taking the place of a wait.
  static let arrive = Animation.easeOut(duration: 0.3)
  static let fade = Animation.easeOut(duration: 0.2)
  static let press = Animation.easeOut(duration: 0.15)
}

// MARK: Buttons

/// Every tappable control compresses to 0.98 on press. Disabled controls never move.
struct Press: ButtonStyle {
  @Environment(\.accessibilityReduceMotion) private var reduce
  @Environment(\.isEnabled) private var enabled
  func makeBody(configuration: Configuration) -> some View {
    configuration.label
      .scaleEffect(configuration.isPressed && enabled && !reduce ? 0.98 : 1)
      // With Reduce Motion the press dims in place instead of scaling.
      .opacity(enabled ? (configuration.isPressed && reduce ? 0.6 : 1) : 0.4)
      .animation(Motion.press, value: configuration.isPressed)
  }
}

/// High-emphasis action: ink capsule. At most one per screen.
struct Primary: ButtonStyle {
  @Environment(\.accessibilityReduceMotion) private var reduce
  @Environment(\.isEnabled) private var enabled
  func makeBody(configuration: Configuration) -> some View {
    configuration.label
      .font(Typeface.headline)
      .foregroundStyle(Palette.canvas)
      .multilineTextAlignment(.center)
      .padding(.horizontal, 20)
      .frame(maxWidth: .infinity, minHeight: 52)
      .background(Palette.ink, in: Capsule())
      .scaleEffect(configuration.isPressed && enabled && !reduce ? 0.98 : 1)
      // With Reduce Motion the press dims in place instead of scaling.
      .opacity(enabled ? (configuration.isPressed && reduce ? 0.6 : 1) : 0.35)
      .animation(Motion.press, value: configuration.isPressed)
  }
}

/// Medium emphasis: raised capsule.
struct Secondary: ButtonStyle {
  var compact = false
  @Environment(\.accessibilityReduceMotion) private var reduce
  @Environment(\.isEnabled) private var enabled
  func makeBody(configuration: Configuration) -> some View {
    configuration.label
      .font(compact ? Typeface.callout.weight(.medium) : Typeface.headline)
      .foregroundStyle(Palette.ink)
      .multilineTextAlignment(.center)
      .padding(.horizontal, compact ? 14 : 20)
      .frame(maxWidth: compact ? nil : .infinity, minHeight: compact ? 44 : 52)
      .background(configuration.isPressed ? Palette.fill : Palette.raised, in: Capsule())
      .overlay(Capsule().strokeBorder(Palette.hairline))
      .scaleEffect(configuration.isPressed && enabled && !reduce ? 0.98 : 1)
      // With Reduce Motion the press dims in place instead of scaling.
      .opacity(enabled ? (configuration.isPressed && reduce ? 0.6 : 1) : 0.4)
      .contentShape(Capsule())
      .animation(Motion.press, value: configuration.isPressed)
  }
}

/// For a button that is most of a larger card: the card answers the press, not just the words in it.
struct PressReport: ButtonStyle {
  @Binding var pressed: Bool
  func makeBody(configuration: Configuration) -> some View {
    configuration.label.onChange(of: configuration.isPressed) { _, now in pressed = now }
  }
}

/// The press itself, for a surface whose button reports with `PressReport`.
struct Pressable: ViewModifier {
  let pressed: Bool
  @Environment(\.accessibilityReduceMotion) private var reduce
  func body(content: Content) -> some View {
    content
      .scaleEffect(pressed && !reduce ? 0.98 : 1)
      .opacity(pressed && reduce ? 0.6 : 1)
      .animation(Motion.press, value: pressed)
  }
}

extension ButtonStyle where Self == Press { static var press: Press { Press() } }
extension ButtonStyle where Self == Primary { static var primary: Primary { Primary() } }
extension ButtonStyle where Self == Secondary {
  static var secondary: Secondary { Secondary() }
  static var chip: Secondary { Secondary(compact: true) }
}

// MARK: Surfaces

extension View {
  /// The page background. Applied once per screen root.
  func canvas() -> some View {
    background(Palette.canvas.ignoresSafeArea())
  }
  /// A single bordered block for content that must read as one unit, such as an approval.
  /// Never nest blocks.
  func block(padding: CGFloat = Space.m) -> some View {
    self.padding(padding)
      .background(Palette.raised, in: RoundedRectangle(cornerRadius: Radius.block, style: .continuous))
      .overlay(
        RoundedRectangle(cornerRadius: Radius.block, style: .continuous).strokeBorder(Palette.hairline)
      )
  }
  /// Content entering the screen once: opacity, 12 pt rise and a 4 pt blur, or opacity alone
  /// when Reduce Motion is on.
  func entrance(_ shown: Bool, delay: Double = 0) -> some View {
    modifier(Entrance(shown: shown, delay: delay))
  }
  /// Consistent list styling for plain lists on the canvas.
  /// A section header for plain lists. Plain lists pin headers while scrolling, so the header
  /// gets the canvas behind it and spans the full width instead of letting rows show through.
  func pinnedHeader() -> some View {
    frame(maxWidth: .infinity, alignment: .leading)
      .padding(.horizontal, Space.m)
      .padding(.top, Space.m)
      .padding(.bottom, Space.xs)
      .background(Palette.canvas)
      .listRowInsets(EdgeInsets())
      .textCase(nil)
  }
  func plainRows() -> some View {
    listStyle(.plain).scrollContentBackground(.hidden).canvas()
  }
  func formStyle() -> some View {
    scrollContentBackground(.hidden).canvas()
  }
}

private struct Entrance: ViewModifier {
  let shown: Bool
  let delay: Double
  @Environment(\.accessibilityReduceMotion) private var reduce
  func body(content: Content) -> some View {
    content
      .opacity(shown ? 1 : 0)
      .offset(y: shown || reduce ? 0 : 12)
      .blur(radius: shown || reduce ? 0 : 4)
      .animation(.easeOut(duration: 0.3).delay(delay), value: shown)
  }
}

/// A transition for inserted rows and messages.
extension AnyTransition {
  static var rise: AnyTransition {
    .asymmetric(
      insertion: .opacity.combined(with: .offset(y: 8)),
      removal: .opacity)
  }
}

// MARK: Components

/// Section heading in sentence case. Quiet, never louder than content.
struct SectionLabel: View {
  let text: String
  var trailing: String?
  var action: (() -> Void)?
  init(_ text: String, trailing: String? = nil, action: (() -> Void)? = nil) {
    self.text = text
    self.trailing = trailing
    self.action = action
  }
  var body: some View {
    HStack(alignment: .firstTextBaseline) {
      Text(text).font(Typeface.label).foregroundStyle(Palette.secondary)
        .accessibilityAddTraits(.isHeader)
      Spacer()
      if let trailing, let action {
        Button(trailing, action: action).font(Typeface.label).foregroundStyle(Palette.secondary)
          .buttonStyle(.press)
      }
    }
  }
}

/// State is always text plus a symbol, never color alone.
struct Status: View {
  enum Tone { case neutral, positive, caution, critical, live }
  let text: String
  let symbol: String
  var tone: Tone = .neutral
  var color: Color {
    switch tone {
    case .neutral: Palette.secondary
    case .positive: Palette.positive
    case .caution: Palette.caution
    case .critical: Palette.critical
    case .live: Palette.ember
    }
  }
  var body: some View {
    Label {
      Text(text).foregroundStyle(tone == .neutral ? Palette.secondary : color)
    } icon: {
      Image(systemName: symbol).foregroundStyle(color).imageScale(.small)
    }
    .font(Typeface.meta)
    .labelStyle(Tight())
  }
}

struct Tight: LabelStyle {
  func makeBody(configuration: Configuration) -> some View {
    HStack(spacing: 5) {
      configuration.icon
      configuration.title
    }
  }
}

/// Memo's mark: a small blue dot. It breathes while Memo is working.
struct MemoMark: View {
  var size: CGFloat = 10
  var active = false
  @Environment(\.accessibilityReduceMotion) private var reduce
  @State private var phase = false
  var body: some View {
    Circle()
      .fill(Palette.ember)
      .frame(width: size, height: size)
      .scaleEffect(active && !reduce && phase ? 0.72 : 1)
      .opacity(active && reduce && phase ? 0.5 : 1)
      .animation(
        active ? .easeInOut(duration: 0.9).repeatForever(autoreverses: true) : .default,
        value: phase
      )
      .onAppear { phase = active }
      .onChange(of: active) { _, v in phase = v }
      .accessibilityHidden(true)
  }
}

/// A list row: title, optional detail, optional trailing value. No icons unless they carry meaning.
struct Row<Trailing: View>: View {
  let title: String
  var detail: String?
  var lines = 2
  @ViewBuilder var trailing: Trailing
  /// The largest text needs more lines before anything is cut off.
  @Environment(\.dynamicTypeSize) private var size
  init(_ title: String, detail: String? = nil, lines: Int = 2, @ViewBuilder trailing: () -> Trailing) {
    self.title = title
    self.detail = detail
    self.lines = lines
    self.trailing = trailing()
  }
  var body: some View {
    HStack(alignment: .firstTextBaseline, spacing: Space.s) {
      VStack(alignment: .leading, spacing: 3) {
        Text(title).font(Typeface.body).foregroundStyle(Palette.ink).lineLimit(size.isAccessibilitySize ? max(lines, 5) : lines)
        if let detail, !detail.isEmpty {
          Text(detail).font(Typeface.meta).foregroundStyle(Palette.secondary).lineLimit(size.isAccessibilitySize ? 6 : 2)
        }
      }
      Spacer(minLength: 0)
      trailing
    }
    .padding(.vertical, 10)
    .contentShape(Rectangle())
  }
}
extension Row where Trailing == EmptyView {
  init(_ title: String, detail: String? = nil, lines: Int = 2) {
    self.init(title, detail: detail, lines: lines) { EmptyView() }
  }
}

/// Empty and error states: a sentence that says what to do next, and at most one action.
struct Quiet: View {
  let title: String
  var message: String?
  var action: String?
  var perform: (() -> Void)?
  var body: some View {
    VStack(alignment: .leading, spacing: Space.xs) {
      Text(title).font(Typeface.headline).foregroundStyle(Palette.ink)
      if let message {
        Text(message).font(Typeface.callout).foregroundStyle(Palette.secondary)
          .fixedSize(horizontal: false, vertical: true)
      }
      if let action, let perform {
        Button(action, action: perform).buttonStyle(.chip).padding(.top, Space.xs)
      }
    }
    .frame(maxWidth: .infinity, alignment: .leading)
  }
}

struct Hairline: View {
  var body: some View { Rectangle().fill(Palette.hairline).frame(height: 1 / 3) }
}

extension Date {
  var relative: String {
    let cal = Calendar.current
    if cal.isDateInToday(self) { return formatted(date: .omitted, time: .shortened) }
    if cal.isDateInYesterday(self) { return "Yesterday" }
    if abs(timeIntervalSinceNow) < 6 * 86400 { return formatted(.dateTime.weekday(.wide)) }
    return formatted(.dateTime.month(.abbreviated).day())
  }
  /// The day in a few characters, for a row that isn't under a heading.
  var dayLabel: String {
    let cal = Calendar.current
    if cal.isDateInToday(self) { return "Today" }
    if cal.isDateInYesterday(self) { return "Yesterday" }
    return cal.isDate(self, equalTo: .now, toGranularity: .year)
      ? formatted(.dateTime.month(.abbreviated).day()) : formatted(.dateTime.month(.abbreviated).day().year())
  }
  var dayHeading: String {
    let cal = Calendar.current
    if cal.isDateInToday(self) { return "Today" }
    if cal.isDateInYesterday(self) { return "Yesterday" }
    return cal.isDate(self, equalTo: .now, toGranularity: .year)
      ? formatted(.dateTime.weekday(.wide).month(.wide).day()) : formatted(.dateTime.month(.wide).day().year())
  }
}
