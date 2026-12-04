import { test } from '@e2e-dev/desktop';
import { expect } from 'e2e';

test.describe('起動', () => {
  test('UIテストモードで両ペインを表示する', async ({ app, screen }) => {
    await app.open();

    await expect(screen.getByTestId('provider-browser-pane-primary')).toBeAttached();
    await expect(screen.getByTestId('provider-browser-pane-secondary')).toBeAttached();
    await expect(screen.getByTestId('saved-location-PKPaneUITestNetwork')).toBeAttached();
  });
});
