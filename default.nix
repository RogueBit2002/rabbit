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
					hash = "sha256-kIzxaslOUKifBfDPTr83uzIczI3iUVT4gjvAtxPTu+Y="; #"sha256-CvILlzloWj+VmPP/Hdo4TCk/mj8+lunPhpCUOZVVyKo=";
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
