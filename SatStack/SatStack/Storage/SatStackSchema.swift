import Foundation
import SwiftData

// MARK: - Schema versions

/// Version 1 of the SwiftData schema: `PersistedItem` exactly as it shipped before the
/// schema was versioned, so stores created by earlier builds keep opening unchanged.
///
/// To change the model later: freeze this version by nesting a copy of the current
/// `PersistedItem` inside this enum, add `SatStackSchemaV2` with the new model, and
/// add a stage from V1 to V2 in `SatStackMigrationPlan`.
enum SatStackSchemaV1: VersionedSchema {
    static let versionIdentifier = Schema.Version(1, 0, 0)

    static var models: [any PersistentModel.Type] {
        [PersistedItem.self]
    }
}

// MARK: - Migration plan

/// Every schema version in order, and the migrations between them.
enum SatStackMigrationPlan: SchemaMigrationPlan {
    static var schemas: [any VersionedSchema.Type] {
        [SatStackSchemaV1.self]
    }

    /// No migrations yet: V1 is the only version.
    static var stages: [MigrationStage] {
        []
    }
}
