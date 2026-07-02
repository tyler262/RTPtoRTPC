# vendor/

Holds the MediaMTX release tarball(s) used for offline installation
(`mediamtx_<version>_linux_<arch>.tar.gz`).

- `scripts/install.sh` looks here first and only downloads if nothing matches.
- `scripts/make-offline-bundle.sh` downloads into here, then packs the whole
  repo (including this directory) into `dist/` for transfer to servers
  without internet access.

Tarballs are gitignored by default. If you want the git repo itself to be
fully self-contained for offline installs, remove the `vendor/*.tar.gz` line
from `.gitignore` and commit the tarball.
