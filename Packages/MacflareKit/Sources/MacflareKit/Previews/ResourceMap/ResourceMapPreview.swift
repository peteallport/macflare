// Created by Peter C. Allport on 12/18/26.

#if DEBUG
import SwiftUI

extension ResourceMap {
    @MainActor static var sample: Self {
        DemoEnvironment.connections(DemoEnvironment.edgeWorker, rows: DemoEnvironment.sample(count: 11).resources)
    }

    static var dnsSample: Self {
        let zone = Resource(id: .init(type: "zone", raw: "example"), name: "demo.test", zone: nil, tags: nil)
        let record = Resource(id: .init(type: "dns_record", raw: "mail"), name: "clk._domainkey.morning-horizon.demo.test",
                              zone: zone.id.raw, tags: nil)
        return ResourceMap(record, rows: [zone, record])
    }
}

#Preview("Resource Map") {
    ConnectionDiagram(map: .sample)
        .frame(width: 1080, height: 520)
}

#Preview("DNS Record") {
    ConnectionDiagram(map: .dnsSample)
        .frame(width: 946, height: 298)
}
#endif
