{ ... }: {
	perSystem = { pkgs, lib, config, ... }: {	
		packages.default = config.packages.rabbit;
		packages.rabbit = pkgs.callPackage
			({
				zig,
				stdenv
			}: stdenv.mkDerivation {
				name = "rabbit";
				version = "0.0.1";

				src = ./.;
				
				nativeBuildInputs = [ zig ];

				buildPhase = ''
					export ZIG_GLOBAL_CACHE_DIR=$TMPDIR/zig-cache
        			export ZIG_LOCAL_CACHE_DIR=$TMPDIR/zig-local-cache

					zig build
				'';

				installPhase = ''
					mkdir -p $out/bin
					cp zig-out/bin/rabbit $out/bin/rabbit
				'';
			}) { };
		
		devShells.default = pkgs.mkShell {
			inputsFrom = [ config.packages.rabbit ];
		};
	};
}
