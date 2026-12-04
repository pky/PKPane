import Darwin
import SwiftUI

if CommandLine.arguments.contains("-pkpane-ui-testing") {
  setenv("PKPANE_UI_TESTING", "1", 1)
}

PKPaneApp.main()
