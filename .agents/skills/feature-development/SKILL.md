---
name: feature-development
description: Add a Macflare feature with matching MVC(N) ownership and tests.
---

# Feature Development

Preview destinations with `bin/macflare feature NAME`. Inspect the files before `--apply`. Skip scaffolding for changes to existing features. Keep domain types and service rules in Model, workflow state in Controller, presentation in View, and isolated examples in Previews. Put feature clients under Model/NAME/Network and shared HTTP work in Model/Network.

Prefer native controls. Only promote reusable views to View/Components. Use localized Title Case labels, keyboard actions, and explicit state inputs. Add a Swift Testing case and refresh the atlas.
