//
//  Print.swift
//  ClearDrive
//
//  The app's own `print`, in place of Swift's for every file in the app. Development builds print
//  as before. Release builds print nothing at all, so no VIN, car, reading or server reply can
//  reach a phone's log, whatever a line somewhere prints. There the line is not even put together,
//  and its words are not in the app.
//

import Foundation

#if DEBUG
nonisolated func print(_ item: @autoclosure () -> Any) {
    Swift.print(item())
}
#else
@inline(__always)
nonisolated func print(_ item: @autoclosure () -> Any) {}
#endif
