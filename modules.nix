{ self, ... }: {
	flake.homeModules.default = self.homeModules.rabbit;
	flake.homeModules.rabbit = { pkgs, lib, config, ... }: let
		cfg = config.programs.rabbit;

		toml = pkgs.formats.toml { };
	in {
		options.programs.rabbit = {
			enable = lib.mkEnableOption "Enable Rabbit";

			package = lib.mkOption {
				type = lib.types.package;
				default = self.packages.${pkgs.stdenv.hostPlatform.system}.rabbit;
			};

			settings = {
				actions = lib.mkOption {
					type = lib.types.attrsOf (lib.types.submodule {
						options = {
							command = lib.mkOption {
								type = lib.types.str;
							};

							description = lib.mkOption {
								type = lib.types.nullOr lib.types.str;
								default = null;
							};

							argument = lib.mkOption {
								type = lib.types.enum [ "none" "optional" "required"];
								default = "none";
							};
						};
					});
				};
		
				hooks = {
					pre = lib.mkOption {
						type = lib.types.listOf (lib.types.submodule {
							options = {
								actions = lib.mkOption {
									type = lib.types.listOf lib.types.str;
								};

								command = lib.mkOption {
									type = lib.types.str;
								};

								required = lib.mkOption {
									type = lib.types.bool;
									default = false;
								};
							};
						});
					};

					concurrent = lib.mkOption {
						type = lib.types.listOf (lib.types.submodule {
							options = {
								actions = lib.mkOption {
									type = lib.types.listOf lib.types.str;
								};

								command = lib.mkOption {
									type = lib.types.str;
								};
							};
						});
					};
				};

				bindings = lib.mkOption {
					type = lib.types.attrsOf lib.types.str;
					default = { };
				};
			};
		};
		
		config = lib.mkIf cfg.enable {
			home.packages = [ cfg.package ];

			xdg.configFile."rabbit/config.toml".source = toml.generate "rabbit-config.toml" {
				
				# toml parser can't handle null values, so we have to remove them
				actions = builtins.foldl' (acc: n: let
					a = cfg.settings.actions.${n};
					s = if a.description == null then builtins.removeAttrs a [ "description" ] else a;
				in acc // { ${n} = s; }) {} (builtins.attrNames cfg.settings.actions);
				inherit (cfg.settings) hooks bindings;
			};
		};
	};
}
