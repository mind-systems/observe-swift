import Foundation

struct Resource: Codable, Equatable {
    let attributes: [KeyValue]
}

struct ResourceConfig {
    let project: String
    let service: String
    let instanceId: String

    func resource() -> Resource {
        Resource(attributes: [
            KeyValue("project", string: project),
            KeyValue("service.name", string: service),
            KeyValue("service.instance.id", string: instanceId),
        ])
    }
}

func makeResourceConfig(project: String, service: String) -> ResourceConfig {
    ResourceConfig(
        project: project,
        service: service,
        instanceId: UUID().uuidString
    )
}
