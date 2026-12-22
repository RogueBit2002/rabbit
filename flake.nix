{
	inputs = {
		flake-parts.url = "github:hercules-ci/flake-parts?rev=63bf28d1422cb81de4e64a29cb4c7b92ca5d97fc";		
		import-tree.url = "github:vic/import-tree?ref=v0.3.0";
		nixpkgs.url = "github:NixOS/nixpkgs/nixos-26.11";
		home-manager.url = "github:nix-community/home-manager/release-26.11";
	};

	outputs = inputs: inputs.flake-parts.lib.mkFlake
		{ inherit inputs; }
		(inputs.import-tree
			(i: i.filterNot (inputs.nixpkgs.lib.hasInfix "/."))
			(i: i.filterNot (path: path == "/flake.nix"))
			(i: i ./.));
}
