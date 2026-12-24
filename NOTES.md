# Notes
> This is really just for *me* to keep track of thoughts. Some stuff may sound schizo without context

Perspective change (maybe?)

- Module -> Action
- Binding -> Mapping
- Remove ctrl, it's stinky
- Treat more like (neo)vim, where commands auto-submit
- ^^ probably requires command a-zA-Z0-9 + few extra characters


Cut up into smaller pieces?

- Execution/Engine/ActionDoer
    - Maintains a ds for actions and hooks 
    - Handles execution
- Bindings data structure
    - Just a DS
    - Can query if a string is a binding
        - Also check if string is a *prefix* of a binding (useful for "parent" bindings)
    - A binding also has a description (inherited from app config action description?)
