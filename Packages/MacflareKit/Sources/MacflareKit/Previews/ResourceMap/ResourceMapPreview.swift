// Created by Peter C. Allport on 12/18/26.

#if DEBUG
import SwiftUI

extension ResourceMap {
    @MainActor static var sample: Self {
        DemoEnvironment.connections(DemoEnvironment.edgeWorker, rows: DemoEnvironment.sample(count: 11).resources)
    }
}

#Preview("Resource Map") {
    ConnectionDiagram(map: .sample)
        .frame(width: 1080, height: 520)
}
#endif
