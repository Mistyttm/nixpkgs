{
  lib,
  callPackage,
}:
lib.packagesFromDirectoryRecursive {
  # Add the gaming team to every plugin in the set
  callPackage =
    path: args:
    (callPackage path args).overrideAttrs (prevAttrs: {
      meta = prevAttrs.meta // {
        teams = (prevAttrs.meta.teams or [ ]) ++ [ lib.teams.gaming ];
      };
    });
  directory = ./plugins;
}
