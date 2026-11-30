import SwiftUI

/// What Edit → Find does: the library publishes one that shows its search
/// and puts the cursor in the field, so ⌘F lands there.
struct FindAction {
  var run: () -> Void
}

private struct FindActionKey: FocusedValueKey {
  typealias Value = FindAction
}

extension FocusedValues {
  var find: FindAction? {
    get { self[FindActionKey.self] }
    set { self[FindActionKey.self] = newValue }
  }
}

/// The app's menu commands: for now, Edit → Find (⌘F).
public struct JiggleCommands: Commands {
  @FocusedValue(\.find) private var find

  public init() {}

  public var body: some Commands {
    CommandGroup(after: .textEditing) {
      Button("Find") { find?.run() }
        .keyboardShortcut("f")
        .disabled(find == nil)
    }
  }
}
