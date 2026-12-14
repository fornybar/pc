{
  config,
  lib,
  pkgs,
  ...
}:
let
  inherit (config.security) sudo sudo-rs;
  sudoEnabled = sudo.enable || sudo-rs.enable;

  etcTarget = target: lib.removePrefix "./" (lib.path.subpath.normalise "./${target}");
  etcSources = lib.mapAttrs' (_: file: lib.nameValuePair (etcTarget file.target) "${file.source}") (
    lib.filterAttrs (_: file: file.enable) config.environment.etc
  );

  defaultSudoers = etcSources.sudoers or (throw "PC requires a managed /etc/sudoers file.");
  sudoers = if sudo-rs.enable then etcSources.sudoers-rs or defaultSudoers else defaultSudoers;

  checkConfigFile =
    {
      file,
      rejectWhen,
      message,
    }:
    ''
      awk '
        BEGIN { IGNORECASE = 1 }
        { sub(/#.*/, ""); sub(/\r+$/, "") }
        /\\$/ { exit 1 }
        ${rejectWhen} { exit 1 }
      ' ${lib.escapeShellArg (etcSources.${file} or "/dev/null")} || reject ${lib.escapeShellArg message}
    '';

  checkNsswitch = checkConfigFile {
    file = "nsswitch.conf";
    rejectWhen = ''/^[ \t]*sudoers:/ && !/^[ \t]*sudoers:[ \t]*files[ \t\r]*$/'';
    message = "PC requires local sudoers rules. Use 'sudoers: files' without modifiers in nsswitch.conf.";
  };
  checkSudoConf = checkConfigFile {
    file = "sudo.conf";
    rejectWhen = ''$1 == "Plugin" || ($1 == "Path" && $2 == "plugin_dir")'';
    message = "PC cannot verify sudo policy plugins. Use the default policy in /etc/sudo.conf.";
  };
in
{
  assertions = [
    {
      assertion =
        (sudo.enable -> sudo.wheelNeedsPassword) && (sudo-rs.enable -> sudo-rs.wheelNeedsPassword);
      message = "PC requires wheelNeedsPassword = true for sudo and sudo-rs.";
    }
    {
      assertion = sudoEnabled -> !(etcSources ? ".");
      message = "PC cannot verify sudo rules from a wildcard targeting all of /etc.";
    }
  ];

  system.checks = lib.optional sudoEnabled (
    pkgs.runCommandLocal "check-sudo-password"
      {
        inherit sudoers;
        nativeBuildInputs = [
          pkgs.sudo
          pkgs.jq
        ];
      }
      ''
        reject() {
          echo "$1" >&2
          exit 1
        }

        ${lib.optionalString sudo.enable (checkNsswitch + checkSudoConf)}
        awk -v rust=${lib.boolToString sudo-rs.enable} '
          /^[ \t]*@include/ || /^#include(dir)?[ \t]/ { exit 1 }
          rust == "true" && /^[ \t]*#include(dir)?([^[:alnum:]_]|$)/ { exit 1 }
        ' "$sudoers" || reject "PC cannot verify external sudoers rules. Define them in the NixOS configuration."

        ${lib.optionalString sudo-rs.enable ''
          ${sudo-rs.package}/bin/visudo -c -f "$sudoers"
        ''}
        cvtsudoers -f json "$sudoers" > policy.json
        jq -e 'all(.. | objects; .authenticate != false and (.exempt_group | not))' policy.json > "$out" ||
          reject "PC forbids passwordless sudo. Remove NOPASSWD, !authenticate or exempt_group."
      ''
  );
}
