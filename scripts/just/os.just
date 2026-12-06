set working-directory := "../.."

[doc('Build maco without activating it or running repository lint and flake checks.')]
build:
  nh os build --hostname maco --no-update-lock-file --no-write-lock-file .#maco

[doc('Temporarily activate maco without changing the boot default or running repository checks; requires approval.')]
test:
  nh os test --hostname maco --ask --no-update-lock-file --no-write-lock-file .#maco

[doc('Activate maco and change the boot default without editing source; requires approval.')]
switch LABEL="":
  @scripts/sh/os.sh {{quote(LABEL)}}
