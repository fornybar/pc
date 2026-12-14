inputs: {
  test-nix-module = import ./test-nix.nix inputs;
  test-paretosecurity = inputs.nixpkgs.legacyPackages.x86_64-linux.testers.testVersion {
    package = inputs.self.packages.x86_64-linux.paretosecurity;
  };
  test-module-users = import ./test-users.nix inputs;
  test-sudo = import ./test-sudo.nix inputs;
  test-nix-access-tokens = import ./test-nix-access-tokens.nix inputs;
}
