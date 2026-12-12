#if DEBUG
import ComposableArchitecture

/// TCA's state dumps (TestStore diffs, `_printChanges`) reflect every property; hide the test password there too.
extension TestAccount: CustomDumpReflectable {
    var customDumpMirror: Mirror {
        Mirror(self, children: ["label": label, "email": email, "password": "<redacted>"], displayStyle: .struct)
    }
}
#endif
