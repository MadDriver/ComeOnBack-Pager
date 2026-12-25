//
//  HeaderView.swift
//  ComeOnBack
//
//  Created by user on 7/4/23.
//

import SwiftUI

struct HeaderView: View {
    var clock: () -> Date = Date.init
    @State var now = Date()
    @EnvironmentObject var pagingVM: PagingViewModel

    // Not from a DateFormatter: that follows an iPad set to 12 hours, whatever its format says.
    private var localTimeString: String { pagingVM.clock.time(at: now).stringValue }
    private var utcTimeString: String { FacilityClock(zone: "GMT").time(at: now).stringValue }
    private var timeOnThisIPad: String? { pagingVM.clock.timeOnThisIPad(at: now)?.stringValue }

    var updateTimer: Timer {
        Timer.scheduledTimer(withTimeInterval: 1, repeats: true, block: { _ in
            now = clock()
        })
    }
    
    /// Which of the two times it is. Dimmer than the digits, which are what people look for.
    private func mark(_ letter: String) -> Text {
        Text(" " + letter).foregroundColor(.quiet)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: Spacing.sm) {
                (Text(localTimeString) + mark("L"))
                    .accessibilityLabel("\(localTimeString) at the facility")
                Text("·").foregroundStyle(Color.quiet).accessibilityHidden(true)
                (Text(utcTimeString) + mark("Z"))
                    .accessibilityLabel("\(utcTimeString) Zulu")
            }
            .font(.system(.title2).weight(.semibold).monospacedDigit())
            if let timeOnThisIPad {
                Text("\(timeOnThisIPad) on this iPad")
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(Color.quiet)
            }
        }
        .onAppear {
            now = clock()
            let _ = updateTimer
        }
    }
    

}

#if DEBUG
struct HeaderView_Previews: PreviewProvider {
    static var previews: some View {
        HeaderView()
            .environmentObject(PagingViewModel.preview)
    }
}
#endif
