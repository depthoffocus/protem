import Foundation

/// An environment-variable name/value pair set before the task command runs.
public struct EnvVar: Codable, Equatable {
  public var name: String
  public var value: String

  public init(name: String, value: String) {
    self.name = name
    self.value = value
  }
}

/// A task-command profile: a named, multi-line shell command that runs via
/// `/bin/sh`. The active profile's command is what the app runs when the
/// task starts.
public struct TaskProfile: Codable, Equatable {
  public var id: UUID
  public var name: String
  public var command: String
  /// Environment variables set before the command runs, in order; a later
  /// entry with the same name overrides earlier ones.
  public var environment: [EnvVar]
  /// The base SF Symbol shown for this profile in the profile list and,
  /// while its task runs, in the menu bar (see `ProfileIcons` in the app
  /// target).
  public var iconSymbol: String

  /// The SF Symbol used when a profile has no icon of its own; also the
  /// default for newly created profiles. Lives here (Foundation only) so
  /// the model can decode without the AppKit `ProfileIcons`.
  public static let defaultIconSymbol = "terminal"

  public init(name: String, command: String) {
    self.id = UUID()
    self.name = name
    self.command = command
    self.environment = []
    self.iconSymbol = Self.defaultIconSymbol
  }

  /// Profiles saved before `environment` and `iconSymbol` existed lack
  /// the keys, so decode them as optional rather than failing to load
  /// them.
  public init(from decoder: Decoder) throws {
    let container = try decoder.container(keyedBy: CodingKeys.self)
    id = try container.decode(UUID.self, forKey: .id)
    name = try container.decode(String.self, forKey: .name)
    command = try container.decode(String.self, forKey: .command)
    environment = try container.decodeIfPresent([EnvVar].self, forKey: .environment) ?? []
    iconSymbol =
      try container.decodeIfPresent(String.self, forKey: .iconSymbol)
      ?? Self.defaultIconSymbol
  }
}
