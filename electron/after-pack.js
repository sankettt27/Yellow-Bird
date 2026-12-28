const { execFileSync } = require('child_process');
const path = require('path');

exports.default = async function afterPack(context) {
  if (context.electronPlatformName !== 'win32') return;
  const exeName = `${context.packager.appInfo.productFilename}.exe`;
  const exePath = path.join(context.appOutDir, exeName);
  const iconPath = path.join(__dirname, 'icon.ico');
  const rceditBin = path.join(__dirname, 'node_modules', 'rcedit', 'bin', 'rcedit-x64.exe');

  execFileSync(
    rceditBin,
    [
      exePath,
      '--set-icon', iconPath,
      '--set-product-version', '1.0.18',
      '--set-file-version', '1.0.18',
      '--set-version-string', 'ProductName', 'SKH Transit Admin Portal',
      '--set-version-string', 'FileDescription', 'SKH Transit Admin Portal (Powered by YellowBird)',
      '--set-version-string', 'CompanyName', 'Sapkal Knowledge Hub',
    ],
    { stdio: 'inherit' }
  );
};
