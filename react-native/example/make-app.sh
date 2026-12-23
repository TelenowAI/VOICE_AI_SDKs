#!/bin/bash
# For the checks on GitHub: makes the example app in the folder `Clinic` here, as the README says, with the SDK of this checkout.
#
#   make-app.sh <version of React Native>
set -euo pipefail
sdk=$(cd "$(dirname "$0")/../.." && pwd)
(cd "$sdk/client-web" && npm ci && npm run build)
(cd "$sdk/react-native" && npm ci && npm run build)
packed=$PWD/$(npm pack "$sdk/react-native" | tail -1)
npx --yes @react-native-community/cli init Clinic --version "$1" --install-pods false --skip-git-init
cd Clinic
npm install @telenow/client "$packed"
cp "$sdk/react-native/example/App.tsx" App.tsx
# Nobody is there to press "Talk to us".
python3 - <<'PY'
text = open('App.tsx').read()
here = '  // What the user sees may be another screen'
assert here in text
press = "  useEffect(() => { const later = call ? undefined : setTimeout(start, 1500); return () => clearTimeout(later); }, [call]);\n"
open('App.tsx', 'w').write(text.replace(here, press + here))
PY
