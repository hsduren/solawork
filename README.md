# SolaWork

SolaWork is an independent, open-source macOS SwiftUI frontend for the Codex CLI. It offers three local task workspaces with separate chat histories, project folders, live tool output, interruption, and editable task-forwarding drafts. It does not sign in on your behalf, manage credentials, automate ChatGPT or Dot websites, or switch accounts automatically. It is not affiliated with or endorsed by OpenAI.

## Requirements

- macOS 14 or later
- Xcode 16 or later with Swift and command-line tools (verified with Xcode 27 on Apple silicon)
- A locally installed, authenticated Codex CLI supporting the app-server interface

## Build

```sh
swift test
swift run Codori
```

For an app bundle, run `./build.sh` and open `build/SolaWork.app`.

## Configure

Open the app and choose **Choose launcher directory**. Add an executable file named `c1`, `c2`, or `c3` for each workspace you intend to use. These names are generic slots, not account identifiers. Each launcher should call your installed Codex CLI and forward arguments unchanged. For example, using the path reported by `command -v codex`:

```sh
#!/bin/sh
exec /absolute/path/to/codex "$@"
```

Run `chmod 700` on each trusted launcher, choose a project folder via the folder button, then submit a prompt. Configure and authenticate the official CLI independently before launching. SolaWork does not manage usage limits, and users must follow all applicable service terms and limits.

The interactive client requests workspace-write sandboxing, no network by default, and on-request approvals; the Codex CLI enforces its own permissions. The selected model comes from the installed CLI. Review every approval before granting it. The local task-forwarding menu creates an editable draft; the recipient is chosen manually and no message is sent until you explicitly submit the draft.

Chats and imported attachments are persisted only on your computer in the SolaWork application-support directory. They can contain sensitive information: do not commit those files. This public release uses a separate app data directory from prior private builds and does not import existing histories. The Codex CLI itself sends data according to its configuration and service policies.

The app-server interface may change across CLI versions. Unsupported requests may fail; no web-based fallback is included. Automated protocol tests use mocked CLI processes and do not sign into a live account.

## License

MIT.
