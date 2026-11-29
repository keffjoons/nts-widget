import AppIntents

@available(macOS 14.0, *)
extension Station: AppEnum {
    static var typeDisplayRepresentation: TypeDisplayRepresentation {
        TypeDisplayRepresentation(name: "Station")
    }

    static var caseDisplayRepresentations: [Station: DisplayRepresentation] {
        Dictionary(uniqueKeysWithValues: Station.allCases.map { ($0, DisplayRepresentation(title: LocalizedStringResource(stringLiteral: $0.displayName))) })
    }
}
