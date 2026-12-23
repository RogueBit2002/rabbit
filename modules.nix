{ self, ... }: let
	mkCommonOptions = system: lib: {
		enable = lib.mkEnableOption "Enable Rabbit";

		package = lib.mkOption {
			type = lib.types.package;
			default = self.packages.${system}.rabbit;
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
	
	generateSettings = pkgs: settings: let
		format = pkgs.formats.toml { };
		
		ts = {
			# toml parser can't handle null values, so we have to manuall introduce them
			modules = builtins.map (n: let
				full = settings.modules.${n} // { id = n; };
			in if full.description == null
				then builtins.removeAttrs full [ "description" ]
				else full
			) (builtins.attrNames settings.modules);	
			general = { } 
				// (if settings.general.default_module != null then { inherit (settings.general) default_module; } else { })
				// (if settings.general.default_ctrl_module != null then { inherit (settings.general) default_ctrl_module; } else { });
			hooks = settings.hooks;
			bindings = settings.bindings;
		};
		
	in format.generate "rabbit-config.toml" ts;
	
in {
	flake.homeModules.default = self.homeModules.rabbit;
	flake.homeModules.rabbit = { pkgs, lib, config, ... }: let
		cfg = config.programs.rabbit;
	in {
		options.programs.rabbit = mkCommonOptions pkgs.stdenv.hostPlatform.system lib;
		
		config = lib.mkIf cfg.enable {
			home.packages = [ cfg.package ];

			xdg.configFile."rabbit/config.toml".source = generateSettings pkgs cfg.settings;
		};
	};
}
