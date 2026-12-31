import SwiftUI
import UIKit

/// One of the lesson's films, over and over.
struct LessonLoop: View {
    let lesson: Lesson
    var width: CGFloat = 256
    @Environment(\.accessibilityReduceMotion) private var calm
    @State private var sheet: UIImage?
    @State private var began = Date()

    private var height: CGFloat { width * 2 / 3 }

    var body: some View {
        ZStack {
            Color(red: 0.03, green: 0.04, blue: 0.09)
            if let sheet {
                TimelineView(.animation(minimumInterval: 1 / Lesson.perSecond, paused: calm)) { now in
                    picture(calm ? lesson.still : Int(max(0, now.date.timeIntervalSince(began)) * Lesson.perSecond) % Lesson.frames, of: sheet)
                }
            }
        }
        .frame(width: width, height: height)
        .clipped()
        .task {
            // Not kept (Pictures): a sheet is 22 MB, and it's rarely up.
            guard sheet == nil, let file = Bundle.main.path(forResource: lesson.sheet, ofType: "jpg") else { return }
            sheet = await UIImage(contentsOfFile: file)?.byPreparingForDisplay()
            began = Date()
        }
        .accessibilityHidden(true)
    }

    /// The sheet, moved until the picture is in the window: a hair larger than life, so that none of the next one shows.
    private func picture(_ k: Int, of sheet: UIImage) -> some View {
        let wide = width + 3, high = height + 2
        return Image(uiImage: sheet).resizable()
            .frame(width: wide * CGFloat(Lesson.across), height: high * CGFloat(Lesson.frames / Lesson.across))
            .offset(x: -wide * CGFloat(k % Lesson.across) - 1.5, y: -high * CGFloat(k / Lesson.across) - 1)
            .frame(width: width, height: height, alignment: .topLeading)
    }
}
