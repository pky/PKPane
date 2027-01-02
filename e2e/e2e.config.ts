import { existsSync, readFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';
import { fileURLToPath } from 'node:url';
import type { E2EConfig } from 'e2e';
import { desktop } from '@e2e-dev/desktop';

// scripts/check_all.sh --build-only が作る Debug ビルドを開く。
const appPath = fileURLToPath(
  new URL('../.derived-data/Build/Products/Debug/PKPane.app', import.meta.url),
);
const rebuildMessage = 'scripts/check_all.sh --build-only を実行してから、もう一度お試しください。';
const executablePath = join(appPath, 'Contents', 'MacOS', 'PKPane');
if (!existsSync(executablePath)) {
  throw new Error(`PKPane の Debug ビルドが見つかりません。${rebuildMessage}`);
}

// Xcode が Debug 用 dylib を使う場合、Swift の起動処理はそちらに入る。
const executable = readFileSync(executablePath);
const debugLibraryPath = join(appPath, 'Contents', 'MacOS', 'PKPane.debug.dylib');
const uiTestingArgument = '-pkpane-ui-testing';
const appCode = executable.includes('@rpath/PKPane.debug.dylib\0') && existsSync(debugLibraryPath)
  ? readFileSync(debugLibraryPath)
  : executable;
// ホームを差し替えられないビルドでは、実ユーザーのホームとゴミ箱を操作してしまう。
const homeArgument = '-ui-test-home-path';
if (![uiTestingArgument, homeArgument].every((argument) => appCode.includes(argument + '\0'))) {
  throw new Error(`PKPane の Debug ビルドが UI テスト用の起動引数に対応していません。${rebuildMessage}`);
}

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
          uiTestingArgument,
          '-reset-folder-bookmark',
          '-ui-test-folder-path', fixturePath,
          homeArgument, join(fixturePath, 'home'),
        ],
      },
    },
  ],
  workers: 1,
} satisfies E2EConfig;
