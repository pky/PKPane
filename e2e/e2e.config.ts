import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { fileURLToPath } from 'node:url';
import type { E2EConfig } from 'e2e';
import { desktop } from '@e2e-dev/desktop';

// scripts/check_all.sh --build-only が作る Debug ビルドを開く。
const appPath = fileURLToPath(
  new URL('../.derived-data/Build/Products/Debug/PKPane.app', import.meta.url),
);
// ランナーとワーカーが同じ設定を読む必要があるため、乱数を使わず固定のパスにする。
const fixturePath = join(tmpdir(), 'PKPaneDesktopUITest');

export default {
  targets: [
    {
      name: 'macos',
      engine: desktop(),
      app: {
        appPath,
        launchArguments: [
          '-pkpane-ui-testing',
          '-reset-folder-bookmark',
          '-ui-test-folder-path', fixturePath,
          '-ui-test-network-saved-location',
        ],
      },
    },
  ],
  workers: 1,
} satisfies E2EConfig;
