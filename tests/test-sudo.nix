{ nixpkgs, self, ... }:
let
  system = "x86_64-linux";
  inherit (nixpkgs) lib;
  pkgs = nixpkgs.legacyPackages.${system};
  inherit (self.nixosModules) users security;

  mkConfig =
    module: settings:
    (lib.nixosSystem {
      inherit system;
      modules = [
        module
        { system.stateVersion = "25.11"; }
        settings
      ];
    }).config;

  sudoCheck =
    module: settings:
    lib.findFirst (
      drv: drv.name == "check-sudo-password"
    ) (throw "Missing sudo password check") (mkConfig module settings).system.checks;

  rejects =
    message: drv:
    pkgs.testers.testBuildFailure' {
      inherit drv;
      expectedBuilderLogEntries = [ message ];
    };
  rejectsPasswordless = rejects "PC forbids passwordless sudo";
  rejectsInclude = rejects "PC cannot verify external sudoers rules";

  withSudoRules = rules: sudoCheck security { security.sudo.extraConfig = rules; };
  rejectsPluginConfig =
    text:
    rejects "PC cannot verify sudo policy plugins" (
      sudoCheck security {
        environment.etc."sudo.conf".text = text;
      }
    );

  sudoRsModule = {
    security.sudo.enable = false;
    security.sudo-rs.enable = true;
  };
  wheelPasswordDisabled = mkConfig users {
    security.sudo.wheelNeedsPassword = lib.mkForce false;
    security.sudo.configFile = lib.mkForce "%wheel ALL=(ALL) PASSWD: ALL";
  };
in
assert lib.any (
  a: !a.assertion && lib.hasInfix "wheelNeedsPassword" a.message
) wheelPasswordDisabled.assertions;
pkgs.linkFarm "test-sudo" {
  password = sudoCheck users {
    security.sudo.extraConfig = ''
      #include-style notes
      alice ALL=(root) PASSWD: /bin/true # no NOPASSWD
    '';
    environment.etc."sudo.conf".text = "Path askpass /bin/false";
    services.sssd.enable = true;
  };
  noAuth = rejectsPasswordless (withSudoRules "Defaults !authenticate");
  exemptGroup = rejectsPasswordless (withSudoRules "Defaults exempt_group=wheel");
  command = rejectsPasswordless (
    sudoCheck users {
      security.sudo.extraRules = [
        {
          users = [ "alice" ];
          commands = [
            {
              command = "/bin/true";
              options = [ "NOPASSWD" ];
            }
          ];
        }
      ];
    }
  );

  include = rejectsInclude (withSudoRules "#includedir /etc/sudoers.d");
  quotedInclude = rejectsInclude (withSudoRules ''@includedir"/etc/sudoers.d"'');

  sudoRs = sudoCheck security sudoRsModule;
  sudoRsCommand = rejectsPasswordless (
    sudoCheck security {
      imports = [ sudoRsModule ];
      security.sudo-rs.extraConfig = "alice ALL=(root) NOPASSWD: /bin/true";
    }
  );
  preferredPolicy = rejectsPasswordless (
    sudoCheck security {
      imports = [ sudoRsModule ];
      environment.etc.localPolicy = {
        target = "/sudoers-rs";
        text = "alice ALL=(root) NOPASSWD: /bin/true\n";
      };
    }
  );

  directoryRules = rejects "PC requires local sudoers rules" (
    sudoCheck security { system.nssDatabases.sudoers = [ "sss" ]; }
  );
  pluginDirectory = rejectsPluginConfig "Path plugin_dir /etc/sudo-plugins";
  otherPolicy = rejectsPluginConfig "Plugin sudoers_policy sudoers.so sudoers_file=/etc/other";
}
