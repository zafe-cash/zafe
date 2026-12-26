const repo = 'https://github.com/zafe-cash/zafe';

export const appName = 'Zafe 2';
export const appNameTestnet = `${appName} Testnet`;
export const appScheme = 'cash.zafe.app';

export const downloadUrl = process.env.ZAFE_DOWNLOAD_URL || '';
export const testnetUrl = process.env.ZAFE_TESTNET_URL || '';
export const xUrl = 'https://x.com/zafecash';
export const sourceUrl = process.env.ZAFE_SOURCE_URL || repo;
export const playUrl = `https://play.google.com/store/apps/details?id=${appScheme}`;
export const isOnPlay = process.env.ZAFE_PLAY_LIVE === '1';
export const oldAppPlayUrl = 'https://play.google.com/store/apps/details?id=xyz.zafe.zafe';
export const oldAppReleaseUrl = process.env.ZAFE_OLD_APP_URL || `${repo}/releases`;
const tag = downloadUrl.match(/\/releases\/tag\/(app-mainnet-v([0-9][0-9A-Za-z.+-]*))$/);
export const apkVersion = tag ? tag[2] : '';
export const apkUrl = tag ? `${repo}/releases/download/${tag[1]}/zafe-${tag[2]}-mainnet-arm64.apk` : '';
export const apkCertSha256 = (process.env.ZAFE_APP_CERT_SHA256 || '').split(',')[0].replace(/[: \t]/g, '').toLowerCase();
export const getUrl = '/download';
export const getLabel = `Get ${appName}`;
export const specUrl = `${sourceUrl}/blob/main/spec.md`;

export const siteName = 'Zafe';
export const socialImage = {
  path: '/assets/og-mainnet.png',
  width: 1200,
  height: 630,
  alt: 'Zafe: the Zcash multisig for your group',
};

export const csp =
  "default-src 'none'; script-src 'self'; style-src 'self'; img-src 'self'; media-src 'self'; " +
  "font-src 'self'; connect-src 'self'; manifest-src 'self'; base-uri 'none'; form-action 'self'";
