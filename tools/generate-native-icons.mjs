import fs from 'node:fs';
import path from 'node:path';
import sharp from 'sharp';

const lightSvgPath = path.resolve('assets/brand.svg');
const darkSvgPath = path.resolve('assets/brand-dark.svg');
const darkSvgSource = fs.readFileSync(darkSvgPath, 'utf8');

// Full-bleed dark variant for iOS AppIcon.appiconset (Apple applies the squircle mask and rim).
const iosDarkFullBleedSvg = Buffer.from(
  darkSvgSource
    .replaceAll('rx="224"', 'rx="0"')
    .replace(/\s*<rect x="2" y="2" width="1020" height="1020" rx="222"[^/]*\/>\s*/g, '\n'),
);

// Full-bleed grayscale tinted variant for iOS 18 AppIcon.appiconset (luminosity: tinted).
const iosTintedFullBleedSvg = Buffer.from(`<svg xmlns="http://www.w3.org/2000/svg" width="1024" height="1024" viewBox="0 0 1024 1024">
  <defs>
    <linearGradient id="bg-tinted" x1="0%" y1="0%" x2="0%" y2="100%">
      <stop offset="0%" stop-color="#1a1a1a"/>
      <stop offset="55%" stop-color="#101010"/>
      <stop offset="100%" stop-color="#070707"/>
    </linearGradient>
    <linearGradient id="card-tinted" x1="15%" y1="0%" x2="85%" y2="100%">
      <stop offset="0%" stop-color="#bebebe"/>
      <stop offset="50%" stop-color="#9e9e9e"/>
      <stop offset="100%" stop-color="#7c7c7c"/>
    </linearGradient>
    <linearGradient id="card-tinted-rim" x1="15%" y1="0%" x2="85%" y2="100%">
      <stop offset="0%" stop-color="#ffffff" stop-opacity="0.45"/>
      <stop offset="45%" stop-color="#ffffff" stop-opacity="0.08"/>
      <stop offset="100%" stop-color="#ffffff" stop-opacity="0.04"/>
    </linearGradient>
    <linearGradient id="badge-tinted" x1="15%" y1="0%" x2="85%" y2="100%">
      <stop offset="0%" stop-color="#e8e8e8"/>
      <stop offset="100%" stop-color="#c2c2c2"/>
    </linearGradient>
    <filter id="tinted-shadow" x="-18%" y="-14%" width="136%" height="138%">
      <feGaussianBlur in="SourceAlpha" stdDeviation="20"/>
      <feOffset dx="0" dy="18" result="offsetblur"/>
      <feFlood flood-color="#000000" flood-opacity="0.5"/>
      <feComposite in2="offsetblur" operator="in"/>
      <feMerge>
        <feMergeNode/>
        <feMergeNode in="SourceGraphic"/>
      </feMerge>
    </filter>
    <mask id="tinted-cutout">
      <rect x="-120" y="-120" width="920" height="880" fill="#ffffff"/>
      <rect x="557" y="-59" width="153" height="153" rx="53" fill="#000000"/>
    </mask>
  </defs>
  <rect width="1024" height="1024" fill="url(#bg-tinted)"/>
  <g transform="translate(175 195) rotate(-7 337 317)">
    <g filter="url(#tinted-shadow)">
      <g mask="url(#tinted-cutout)">
        <rect width="674" height="634" rx="190" fill="url(#card-tinted)"/>
        <rect x="2" y="2" width="670" height="630" rx="188" fill="none" stroke="url(#card-tinted-rim)" stroke-width="4"/>
      </g>
    </g>
    <path d="M281 179 Q267 170 267 191 L267 443 Q267 464 285 453 L477 331 Q495 319 477 307Z" fill="#ffffff"/>
    <rect x="577" y="-39" width="113" height="113" rx="33" fill="url(#badge-tinted)"/>
  </g>
</svg>`);

// Standalone rounded previews in assets/.
await sharp(lightSvgPath).resize(1024, 1024).png().toFile(path.resolve('assets/icon.png'));
await sharp(darkSvgPath).resize(1024, 1024).png().toFile(path.resolve('assets/icon-dark.png'));

// iOS 18+ AppIcon.appiconset (Single Size: Any/Light, Dark, Tinted).
const assetPath = path.resolve('app/ios/Runner/Assets.xcassets/AppIcon.appiconset');
const manifest = JSON.parse(fs.readFileSync(path.join(assetPath, 'Contents.json'), 'utf8'));
const expectedIosFiles = new Set();

for (const image of manifest.images) {
  if (!image.filename) continue;
  expectedIosFiles.add(image.filename);
  const scale = image.scale ? Number(image.scale.replace('x', '')) : 1;
  const size = Math.round(Number(image.size.split('x')[0]) * scale);
  const luminosity = image.appearances?.find(entry => entry.appearance === 'luminosity')?.value;
  const destination = path.join(assetPath, image.filename);

  if (luminosity === 'dark') {
    await sharp(iosDarkFullBleedSvg)
      .resize(size, size)
      .flatten({ background: '#0d0e11' })
      .removeAlpha()
      .png()
      .toFile(destination);
  } else if (luminosity === 'tinted') {
    await sharp(iosTintedFullBleedSvg)
      .resize(size, size)
      .flatten({ background: '#070707' })
      .removeAlpha()
      .grayscale()
      .png()
      .toFile(destination);
  } else {
    await sharp(lightSvgPath)
      .resize(size, size)
      .flatten({ background: '#f1f5ee' })
      .removeAlpha()
      .png()
      .toFile(destination);
  }
}

for (const file of fs.readdirSync(assetPath)) {
  if (file.endsWith('.png') && !expectedIosFiles.has(file)) {
    fs.unlinkSync(path.join(assetPath, file));
  }
}

// Android adaptive icon layers mapped inside the 108dp canvas (66dp guaranteed safe zone with optical centering for the corner badge).
const androidScale = 65 / 1024;
const androidOffsetX = (108 - 1024 * androidScale) / 2 - 0.8;
const androidOffsetY = (108 - 1024 * androidScale) / 2 + 0.9;
const brandTransform = `translate(${androidOffsetX.toFixed(4)} ${androidOffsetY.toFixed(4)}) scale(${androidScale.toFixed(6)}) translate(175 195) rotate(-7 337 317)`;

const androidForegroundLight = Buffer.from(`<svg xmlns="http://www.w3.org/2000/svg" width="1024" height="1024" viewBox="0 0 108 108">
  <defs>
    <mask id="fg-light-cutout">
      <rect x="-120" y="-120" width="920" height="880" fill="#ffffff"/>
      <rect x="557" y="-59" width="153" height="153" rx="53" fill="#000000"/>
    </mask>
  </defs>
  <g transform="${brandTransform}">
    <rect width="674" height="634" rx="190" fill="#d85f3d" mask="url(#fg-light-cutout)"/>
    <path d="M281 179 Q267 170 267 191 L267 443 Q267 464 285 453 L477 331 Q495 319 477 307Z" fill="#ffffff"/>
    <rect x="577" y="-39" width="113" height="113" rx="33" fill="#91ad83"/>
  </g>
</svg>`);

const androidForegroundDark = Buffer.from(`<svg xmlns="http://www.w3.org/2000/svg" width="1024" height="1024" viewBox="0 0 108 108">
  <defs>
    <radialGradient id="fg-ambient-glow" cx="49%" cy="51%" r="34%">
      <stop offset="0%" stop-color="#e06540" stop-opacity="0.18"/>
      <stop offset="60%" stop-color="#d85f3d" stop-opacity="0.05"/>
      <stop offset="100%" stop-color="#0d0e11" stop-opacity="0"/>
    </radialGradient>
    <linearGradient id="fg-card-dark" x1="15%" y1="0%" x2="85%" y2="100%">
      <stop offset="0%" stop-color="#eb7550"/>
      <stop offset="50%" stop-color="#da5e3b"/>
      <stop offset="100%" stop-color="#ba4527"/>
    </linearGradient>
    <linearGradient id="fg-card-rim" x1="15%" y1="0%" x2="85%" y2="100%">
      <stop offset="0%" stop-color="#ffffff" stop-opacity="0.34"/>
      <stop offset="45%" stop-color="#ffffff" stop-opacity="0.06"/>
      <stop offset="100%" stop-color="#ffffff" stop-opacity="0.04"/>
    </linearGradient>
    <linearGradient id="fg-play-dark" x1="0%" y1="0%" x2="0%" y2="100%">
      <stop offset="0%" stop-color="#ffffff"/>
      <stop offset="100%" stop-color="#eef1f5"/>
    </linearGradient>
    <linearGradient id="fg-badge-dark" x1="15%" y1="0%" x2="85%" y2="100%">
      <stop offset="0%" stop-color="#aed49c"/>
      <stop offset="52%" stop-color="#94bb83"/>
      <stop offset="100%" stop-color="#769d66"/>
    </linearGradient>
    <linearGradient id="fg-badge-rim" x1="15%" y1="0%" x2="85%" y2="100%">
      <stop offset="0%" stop-color="#ffffff" stop-opacity="0.36"/>
      <stop offset="50%" stop-color="#ffffff" stop-opacity="0.05"/>
      <stop offset="100%" stop-color="#ffffff" stop-opacity="0.05"/>
    </linearGradient>
    <filter id="fg-card-shadow" x="-22%" y="-18%" width="144%" height="146%">
      <feGaussianBlur in="SourceAlpha" stdDeviation="20"/>
      <feOffset dx="0" dy="20" result="offsetblur"/>
      <feFlood flood-color="#000000" flood-opacity="0.5"/>
      <feComposite in2="offsetblur" operator="in"/>
      <feMerge>
        <feMergeNode/>
        <feMergeNode in="SourceGraphic"/>
      </feMerge>
    </filter>
    <filter id="fg-play-shadow" x="-25%" y="-20%" width="150%" height="150%">
      <feGaussianBlur in="SourceAlpha" stdDeviation="12"/>
      <feOffset dx="0" dy="10" result="offsetblur"/>
      <feFlood flood-color="#4a1305" flood-opacity="0.36"/>
      <feComposite in2="offsetblur" operator="in"/>
      <feMerge>
        <feMergeNode/>
        <feMergeNode in="SourceGraphic"/>
      </feMerge>
    </filter>
    <filter id="fg-badge-shadow" x="-35%" y="-30%" width="170%" height="175%">
      <feGaussianBlur in="SourceAlpha" stdDeviation="12"/>
      <feOffset dx="0" dy="10" result="offsetblur"/>
      <feFlood flood-color="#000000" flood-opacity="0.45"/>
      <feComposite in2="offsetblur" operator="in"/>
      <feMerge>
        <feMergeNode/>
        <feMergeNode in="SourceGraphic"/>
      </feMerge>
    </filter>
    <mask id="fg-dark-cutout">
      <rect x="-120" y="-120" width="920" height="880" fill="#ffffff"/>
      <rect x="557" y="-59" width="153" height="153" rx="53" fill="#000000"/>
    </mask>
  </defs>
  <rect width="108" height="108" fill="url(#fg-ambient-glow)"/>
  <g transform="${brandTransform}">
    <g filter="url(#fg-card-shadow)">
      <g mask="url(#fg-dark-cutout)">
        <rect width="674" height="634" rx="190" fill="url(#fg-card-dark)"/>
        <rect x="2" y="2" width="670" height="630" rx="188" fill="none" stroke="url(#fg-card-rim)" stroke-width="5"/>
      </g>
    </g>
    <path d="M281 179 Q267 170 267 191 L267 443 Q267 464 285 453 L477 331 Q495 319 477 307Z" fill="url(#fg-play-dark)" filter="url(#fg-play-shadow)"/>
    <g filter="url(#fg-badge-shadow)">
      <rect x="577" y="-39" width="113" height="113" rx="33" fill="url(#fg-badge-dark)"/>
      <rect x="578.5" y="-37.5" width="110" height="110" rx="31.5" fill="none" stroke="url(#fg-badge-rim)" stroke-width="4"/>
    </g>
  </g>
</svg>`);

const androidMonochrome = Buffer.from(`<svg xmlns="http://www.w3.org/2000/svg" width="1024" height="1024" viewBox="0 0 108 108">
  <defs>
    <mask id="mono-cutout">
      <rect x="-120" y="-120" width="920" height="880" fill="#ffffff"/>
      <path d="M281 179 Q267 170 267 191 L267 443 Q267 464 285 453 L477 331 Q495 319 477 307Z" fill="#000000"/>
      <rect x="557" y="-59" width="153" height="153" rx="53" fill="#000000"/>
    </mask>
  </defs>
  <g transform="${brandTransform}">
    <rect width="674" height="634" rx="190" fill="#ffffff" mask="url(#mono-cutout)"/>
    <rect x="577" y="-39" width="113" height="113" rx="33" fill="#ffffff"/>
  </g>
</svg>`);

for (const [density, scale] of Object.entries({ mdpi: 1, hdpi: 1.5, xhdpi: 2, xxhdpi: 3, xxxhdpi: 4 })) {
  const folder = path.resolve(`app/android/app/src/main/res/mipmap-${density}`);
  fs.mkdirSync(folder, { recursive: true });
  const size = Math.round(108 * scale);

  await sharp(androidForegroundLight).resize(size, size).png().toFile(path.join(folder, 'ic_launcher_foreground.png'));
  await sharp(androidForegroundDark).resize(size, size).png().toFile(path.join(folder, 'ic_launcher_foreground_dark.png'));
  await sharp(androidMonochrome).resize(size, size).png().toFile(path.join(folder, 'ic_launcher_monochrome.png'));
  await sharp(lightSvgPath).resize(Math.round(48 * scale)).png().toFile(path.join(folder, 'ic_launcher.png'));

  const legacyBackground = path.join(folder, 'ic_launcher_background.png');
  if (fs.existsSync(legacyBackground)) {
    fs.unlinkSync(legacyBackground);
  }
}

console.log('Generated iOS (Light/Dark/Tinted) and Android (Adaptive/Night/Monochrome) app icon assets.');
