import { test } from '@e2e-dev/desktop';
import { expect } from 'e2e';

test.describe('起動', () => {
  test('UIテストモードで両ペインを表示する', async ({ app, screen }) => {
    await app.open();

    await expect(screen.getByTestId('provider-browser-pane-primary')).toBeAttached();
    await expect(screen.getByTestId('provider-browser-pane-secondary')).toBeAttached();
    // UI テスト用モードでは作業状態をテスト用フォルダから読むため、両ペインがそのフォルダを開く。
    // モードに入っていなければ普段の作業状態が復元され、別の場所を開く。
    const fixture = /\/PKPaneDesktopUITest$/;
    await expect(screen.getByTestId('provider-browser-breadcrumbs')).toHaveAccessibleName(fixture);
    await expect(screen.getByTestId('provider-browser-breadcrumbs-secondary')).toHaveAccessibleName(fixture);
  });
});
