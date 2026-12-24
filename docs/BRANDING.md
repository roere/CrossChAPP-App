# CrossChAPP artwork

The original CrossChAPP mark is the crimson C-shaped communication symbol
with interlocking conversation bubbles and neutral lowercase `bni` lettering.
It is the single artwork source for the in-app header, Android launcher,
iOS app icons and F-Droid catalog icon. The CrossChAPP wordmark is typeset
beside it by the shared Flutter widget.

The mark was generated with the built-in image_gen tool on 24 December 2026.
The project owner explicitly approved this design and mechanical Python/Pillow
resizing to the required platform pixel sizes. The master has a transparent
background; iOS and catalog exports receive the required opaque white canvas.
tools/generate_icons.py packages the same artwork without retouching its design.

Master: assets/branding/crosschapp_mark.png. It is distributed under Apache-2.0
to the extent copyright applies. No third-party tree, crown or chapter logo
image is included. BNI is referenced as the intended member network; this
does not grant trademark rights or assert official endorsement.

Generation prompt:

Use case: logo-brand. Create ONE finished original square app logo for CrossChAPP, a chapter-to-chapter member networking app. This is the compact symbol used next to the existing typeset CrossChAPP wordmark, and also as Android/iOS/F-Droid app icon. Design a bold, clean, flat, vector-like geometric C-shaped communication/link symbol, suggesting two chapters connecting or two interlocking conversation shapes. Palette: deep crimson red (#CF1034), charcoal (#242424), with negative space. Centered composition with generous transparent outer margin; main artwork fills roughly 70% of the square and stays inside the central safe circle for adaptive launcher masks. Include exactly the three lowercase letters 'bni' in a clearly legible, neutral rounded sans-serif, placed naturally within the symbol or immediately below it. The letters should remain visually distinct from the known official uppercase BNI wordmark: no imitation of that font, no diagonal cuts, no registered-trademark glyph. No tree, crown, branches, Königsforst wording, map background, extra slogan, mockup, frame, shadow, gradient, texture, watermark, or multiple design options. Do not copy any existing BNI or Königsforst graphic. Do not put 'CrossChAPP' into this compact mark because it will be typeset beside it in the app. Crisp simple shapes that remain recognizable at 48px. Genuine transparent background, high resolution, production-ready PNG appearance.
