{
  runCommand,
  writeText,
  policy,
  nodewd,
}:
let
  policyFile = writeText "dmit-policy.json" (builtins.toJSON policy);
in
runCommand "dmit-export"
  {
    allowedReferences = [ ];
    preferLocalBuild = true;
  }
  ''
    install -Dm644 ${policyFile} bundle/policy.json
    install -m644 ${./deploy.py} bundle/deploy.py
    install -m644 ${nodewd} bundle/nodewd.py
    install -m644 ${./render.py} bundle/render.py
    install -m644 ${./transaction.py} bundle/transaction.py
    if grep -aFq /nix/store/ bundle/*; then
      echo 'DMIT payload contains a Nix store path' >&2
      exit 1
    fi
    mkdir "$out"
    tar --format=ustar --mtime=@1 --owner=0 --group=0 --numeric-owner \
      -C bundle -cf "$out/dmit-export.tar" deploy.py nodewd.py policy.json render.py transaction.py
  ''
