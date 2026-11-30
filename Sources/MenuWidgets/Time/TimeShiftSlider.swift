import SwiftUI
import WidgetsCore

/// The slider under the local time: drag it to move the popup's clocks up to
/// 12 hours back or ahead, a quarter hour at a time. Now is the mark in the
/// middle. The track is lit where the sun is up here and dim where it's down,
/// and the thumb is a sun by day and a moon by night. Drawn here rather than
/// with Slider, which puts a tick at every one of its 97 stops when stepped
/// and has no mark for the middle when not (and MENU_WIDGETS_TIME_SNAPSHOT
/// can't render one).
struct TimeShiftSlider: View {
  @ObservedObject var state: TimeState
  @Environment(\.colorScheme) private var scheme

  static let thumb: CGFloat = 16

  var body: some View {
    let hours = TimeModel.shiftMaxSteps * TimeModel.shiftStepMinutes / 60
    let label = TimeModel.shiftLabel(state.shownMs, state.nowMs)
    let nowMs = state.nowMs
    let coord = state.place(TimeState.here)?.coord
    // Day or night at the shown time, for the thumb; nil without a place.
    let isDay = coord.map { Astro.sunAltitude(state.shownMs, lat: $0.lat, lon: $0.lon) > -0.833 }

    VStack(spacing: 1) {
      GeometryReader { geo in
        // The thumb's center travels half its width short of each end.
        let width = geo.size.width
        let mid = width / 2
        let reach = max(1, mid - Self.thumb / 2)
        let maxSteps = CGFloat(TimeModel.shiftMaxSteps)
        let x = mid + CGFloat(state.shiftSteps) / maxSteps * reach
        // The track's ends are a little past ±12h, where the thumb stops.
        let span = Double(hours) * Astro.hour * Double(mid / reach)
        let toX = { (ms: Double) in mid + CGFloat((ms - nowMs) / span) * mid }
        let days = coord.map {
          Astro.daylightSpans(lat: $0.lat, lon: $0.lon, start: nowMs - span, end: nowMs + span)
        } ?? []
        ZStack(alignment: .leading) {
          Capsule().fill(Color.primary.opacity(0.15)).frame(height: 4)
          ForEach(days, id: \.lowerBound) { d in
            let x0 = max(0, toX(d.lowerBound)), x1 = min(width, toX(d.upperBound))
            Capsule().fill(daylight)
              .frame(width: max(0, x1 - x0), height: 4)
              .offset(x: x0)
          }
          Capsule().fill(Color.primary.opacity(0.45))
            .frame(width: 2, height: 10)
            .offset(x: mid - 1)
          TimeShiftThumb(isDay: isDay)
            .frame(width: Self.thumb, height: Self.thumb)
            .offset(x: x - Self.thumb / 2)
        }
        .frame(maxHeight: .infinity)
        .contentShape(Rectangle())
        .gesture(DragGesture(minimumDistance: 0).onChanged { drag in
          state.setShift(Int(((drag.location.x - mid) / reach * maxSteps).rounded()))
        })
      }
      .frame(height: 20)
      .accessibilityElement()
      .accessibilityLabel("Time")
      .accessibilityValue(label + (isDay.map { $0 ? ", daytime" : ", night" } ?? ""))
      .accessibilityAdjustableAction { direction in
        state.setShift(state.shiftSteps + (direction == .increment ? 1 : -1))
      }

      // ---- The ends, and between them how far from now the clocks are.
      HStack {
        Text("\u{2212}\(hours)h")
        Spacer()
        Text("+\(hours)h")
      }
      .font(.caption)
      .foregroundStyle(.tertiary)
      .overlay {
        HStack(spacing: 4) {
          Text(label)
            .font(.caption)
            .monospacedDigit()
            .foregroundStyle(state.isShifted ? .primary : .secondary)
          if state.isShifted {
            Button { state.setShift(0) } label: {
              Image(systemName: "xmark.circle.fill").font(.caption)
            }
            .buttonStyle(.plain)
            .foregroundStyle(.secondary)
            .help("Back to now (Esc)")
            .accessibilityLabel("Back to now")
          }
        }
      }
    }
  }

  /// The lit stretch of track. In light mode a darker grey would read as
  /// night, so there it's a pale sun color instead.
  private var daylight: Color {
    scheme == .dark ? Color(white: 0.78) : Color(red: 0.96, green: 0.72, blue: 0.2).opacity(0.75)
  }
}

/// The slider's thumb: a sun while the shown time is daytime here, a half-lit
/// moon at night, and a plain knob when there's no place to tell.
private struct TimeShiftThumb: View {
  var isDay: Bool?
  @Environment(\.colorScheme) private var scheme

  var body: some View {
    let dark = scheme == .dark
    ZStack {
      switch isDay {
      case true?:
        // In light mode a rim keeps it apart from the daylight under it.
        Circle().fill(Color(red: 1, green: 0.84, blue: 0.2))
          .overlay(Circle().strokeBorder(Color(red: 0.8, green: 0.5, blue: 0).opacity(dark ? 0 : 0.7), lineWidth: 0.75))
          .shadow(color: dark ? Color(red: 1, green: 0.8, blue: 0.2).opacity(0.7) : .black.opacity(0.3),
                  radius: dark ? 3 : 1.5, y: dark ? 0 : 0.5)
          .transition(.opacity)
      case false?:
        Circle().fill(dark ? Color(white: 0.32) : Color(white: 0.6))
          .overlay(alignment: .trailing) {
            HalfDisc().fill(dark ? Color(white: 0.92) : .white)
          }
          .overlay(Circle().strokeBorder(.black.opacity(dark ? 0.35 : 0.2), lineWidth: 0.75))
          .shadow(color: .black.opacity(0.35), radius: 1.5, y: 0.5)
          .transition(.opacity)
      case nil:
        Circle().fill(dark ? Color(white: 0.85) : Color.white)
          .shadow(color: .black.opacity(0.35), radius: 1.5, y: 0.5)
      }
    }
    .animation(.easeInOut(duration: 0.2), value: isDay)
  }
}

/// The right half of a circle, the moon thumb's lit side.
private struct HalfDisc: Shape {
  func path(in rect: CGRect) -> Path {
    var p = Path()
    let r = min(rect.width, rect.height) / 2
    let c = CGPoint(x: rect.midX, y: rect.midY)
    p.addArc(center: c, radius: r, startAngle: .degrees(-90), endAngle: .degrees(90), clockwise: false)
    p.closeSubpath()
    return p
  }
}
