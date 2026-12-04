import { test } from '@e2e-dev/desktop';
import { expect } from 'e2e';

test.describe('起動', () => {
  test('UIテストモードで両ペインを表示する', async ({ app, screen }) => {
    await app.open();

    await expect(screen.getByTestId('provider-browser-pane-primary')).toBeAttached();
    await expect(screen.getByTestId('provider-browser-pane-secondary')).toBeAttached();
    // UI テストモードで起動すると、指定したフォルダのブックマークが保存され、両ペインがそのフォルダを開く。
    // 通常起動ではフィクスチャ用の引数が無視され、期待するフォルダが開かないためテストが失敗する。
    const fixture = /\/PKPaneDesktopUITest$/;
    await expect(screen.getByTestId('provider-browser-breadcrumbs')).toHaveAccessibleName(fixture);
    await expect(screen.getByTestId('provider-browser-breadcrumbs-secondary')).toHaveAccessibleName(fixture);
  });
});
