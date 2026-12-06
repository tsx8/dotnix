set working-directory := "../.."

gate:
  just repo lint
  just repo check

[doc('Check and build the maco system without editing source or activating it.')]
build: gate
  nh os build --hostname maco --no-update-lock-file --no-write-lock-file .#maco

[doc('Check and temporarily activate maco without editing source or changing the boot default; requires approval.')]
test: gate
  nh os test --hostname maco --ask --no-update-lock-file --no-write-lock-file .#maco

[doc('Activate maco and change the boot default without editing source; requires approval.')]
switch LABEL="":
  @scripts/sh/os.sh {{quote(LABEL)}}
