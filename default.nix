{ ... }: {
	perSystem = { pkgs, lib, config, ... }: {	
		packages.default = config.packages.rabbit;
		packages.rabbit = pkgs.callPackage
			({
				lib,
				zig,
				stdenv,
			}: stdenv.mkDerivation (finalAttrs: {
				pname = "rabbit";
				version = "0.1.0";

				src = lib.fileset.toSource {
					root = ./.;
					fileset = lib.fileset.unions [
						./src
						./build.zig
						./build.zig.zon
					];
				};
						
				nativeBuildInputs = [ zig.hook ];

				zigDeps = zig.fetchDeps {
					inherit (finalAttrs) pname version src;
					fetchAll = true;
					hash = "sha256-eQeH2X5bXhnS4A0yTLSvyWjhnMamCMoXWOoxY/oj0PY=";
				};

				# Make dependencies available in Zig's package cache.
  				postConfigure = ''
    				ln -s ${finalAttrs.zigDeps} "$ZIG_GLOBAL_CACHE_DIR/p"
  				'';

				meta = {
					mainProgram = "rabbit";
				};
			})) { };
		
		devShells.default = pkgs.mkShell {
			inputsFrom = [ config.packages.rabbit ];
		};
	};
}
