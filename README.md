# rabbit
Anything launcher, inspired by otter-launcher (by kuokuo123).

Mainly doing this to learn zig again lol

## Features
- A cool name
- A cute name
- Good shell integration (just `sh` for now)
- Hooks to add extra functionality to existing modules
- Future plans for a better TUI (i promise)
- A cute name

## Installation
Build from source or use this nix flake

## Usage

`rabbit` to run rabbit with the default config (at $XDG_CONFIG_HOME/rabbit/config.toml). Use `--config <path>` to load
specific (and multiple) configuration files. `--config` doesn't load the default configuration; Use `--use-defconf` to
explicitly load the default configuration. Configurations are merged left to right.

Take a look at the [example configuration](https://github.com/RogueBit2002/rabbit/tree/main/config.toml) to get started.
