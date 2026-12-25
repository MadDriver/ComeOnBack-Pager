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
    @EnvironmentObject var displaySettings: DisplaySettings
    
    private func format(in zone: TimeZone) -> DateFormatter {
        let formatter = DateFormatter()
        formatter.timeZone = zone
        if displaySettings.useMilitaryTime {
            formatter.dateFormat = "HH:mm"
        } else {
            formatter.dateFormat = "h:mm a"
        }
        return formatter
    }
    
    var utcFormat: DateFormatter {
        let utcFormatter = DateFormatter()
        utcFormatter.dateFormat = "HH:mm"
        utcFormatter.locale = Locale(identifier: "en_US_POSIX")
        utcFormatter.timeZone = TimeZone(secondsFromGMT: 0)
        return utcFormatter
    }
    
    var localTimeString: String { format(in: pagingVM.clock.timeZone).string(from: now) }
    private var timeOnThisIPad: String? {
        pagingVM.clock.timeOnThisIPad(at: now).map { _ in format(in: NSTimeZone.default).string(from: now) }
    }
    var utcTimeString: String { utcFormat.string(from: now) }
    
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
                    .onTapGesture { displaySettings.useMilitaryTime.toggle() }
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
            .environmentObject(DisplaySettings())
    }
}
#endif
