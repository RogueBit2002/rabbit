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
				general = {
					default_module = lib.mkOption {
						type = lib.types.nullOr lib.types.str;
						default = null;
					};

					default_ctrl_module = lib.mkOption {
						type = lib.types.nullOr lib.types.str;
						default = null;
					};
				};

				modules = lib.mkOption {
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
								modules = lib.mkOption {
									type = lib.types.listOf lib.types.str;
								};

								command = lib.mkOption {
									type = lib.types.str;
								};
							};
						});
					};

					concurrent = lib.mkOption {
						type = lib.types.listOf (lib.types.submodule {
							options = {
								modules = lib.mkOption {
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
				
				# toml parser can't handle null values, so we have to manuall introduce them
				modules = builtins.map (n: let
					full = cfg.settings.modules.${n} // { id = n; };
				in if full.description == null
					then builtins.removeAttrs full [ "description" ]
					else full
				) (builtins.attrNames cfg.settings.modules);	
				general = { } 
					// (if cfg.settings.general.default_module != null then { inherit (cfg.settings.general) default_module; } else { })
					// (if cfg.settings.general.default_ctrl_module != null then { inherit (cfg.settings.general) default_ctrl_module; } else { });
				
				inherit (cfg.settings) hooks bindings;
			};
		};
	};
}
