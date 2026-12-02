# Instructions

## About

1. This is a cross-platform (Windows/MacOS/Linux) command like executable
2. Right now we are dogfooding it, but in ideal state, after release it will respond consistently in any project,
   framework, programming language, AI assistant or release process.
3. The USP of this utility is

   a. Single Dev CX through a unified interface across platforms

   b. Standard process across devs and frameworks

   c. Process audit through heartbeats

   d. Manual vs AI code generation metrics through wakatime heartbeats
4. The multiple option management happens through the following:

   a. Interfaces for forge (`github`|`gitlab`|`gitea`|`forgejo`|`codeberg`), release (`npm`|`hex`|`forge`), forge-tool(`gh`|`glab`|`tea`), commit message (`claude`|`codes`|`agy`|`copilot`), forge-access (`cli`|`api`|`wrapper`)

   b. `just` for task running with standard recipes for platform/OS combination

   c. `mise` will be the standard package manager at run time.

   d. In dev, `mix` will also help.

## The Process

1. Long-running branches: `master`, `dev`, `support/vX`, `release/vX` (type: root, base, support and release respectively). vX is a `major` version, optionally with a `minor` version (v1 or v1.2).
2. Topic branches: `feature`, `bugfix`, `doc`, `test`, `ci`, `refactor`, `chore`, `nfr`
3. Any change starts from a type, branch (<prefix>/<slug>) and worktree (<repo_root>/worktrees/<branch>)
4. No direct commit to local or remote long-running branches, including root, base, support or release branches.
5. All long-running branches change only through a PR, integrated by rebase or fast-forward; no merge commits.
6. Additional base branches can be defined for consolidating large builds.
7. Similarly, additional topic branches can be defined for better understanding.
8. All branch names must be valid (use the format pattern from topic configuration).
9. Hold and request rename if branch name fails validation.
10. The process:

    a. create branch and worktree for a type and topic of change (Human or AI)

    b. Perform changes in the worktree.

    c. Commit locally as much as you want.

    d. Let the code pass through the quality gates

    e. Push code to remote (same branch)

    f. Create PR from branch to its integrateInto target (dev, release/vX or support/vX)

    g. Integrate the PR into that target by rebase or fast-forward after the quality gate clears.

    h. Delete remote and local branch and local worktree.

    i. Write a changelog for the commit

    j. Record if it is a major (breaking), minor or patch change (default is topic config)

## Configuration

1. The configuration is read when the process starts.
2. Any change to the configuration will be read and applied in the next start.
3. The JSON configuration will be like so:

```json
{
    "vf": {
        "namespace": "string",
        "objectFormat": "sha256|sha",
        "forge": {
            "type": "env:VF__FORGE__TYPE",
            "tool": "env:VF__FORGE__TOOL",
            "access": "env:VF__FORGE__ACCESS",
            "token": "env:VF__FORGE__TOKEN",
            "sshAlias": "env:VF__FORGE__SSH_ALIAS",
            "url": "env:VF__FORGE__URL",
            "owner": "env:VF__FORGE__OWNER",
            "repo": "env:VF__FORGE__REPO"
        },
        "gpg": {
            "sign": true,
            "format": "ssh",
            "signingKey": "env:VF__GPG__SIGNING_KEY",
            "email": "env:VF__GPG__EMAIL",
            "allowedSignersFile": "env:VF__GPG__ALLOWED_SIGNERS_FILE"
        },
        "release": {
            "type": "env:VF__RELEASE__TYPE"
        },
        "commitMessage": {
            "type": "env:VF__COMMIT_MESSAGE__TYPE"
        },
        "flow": {
            "root": {
                "master": {
                    "upstreamStrategy": "ff",
                    "downstreamStrategy": "rebase",
                    "tag": "true",
                    "worktree": false
                }
            },
            "base": {
                "dev": {
                    "branchedFrom": "master",
                    "integrateInto": "master",
                    "upstreamStrategy": "ff",
                    "downstreamStrategy": "rebase",
                    "tag": "true|false|optional",
                    "worktree": false
                }
            },
            "support": {
                "support": {
                    "branchedFrom": "master",
                    "integrateInto": "master",
                    "upstreamStrategy": "ff",
                    "downstreamStrategy": "rebase",
                    "prefix": "support",
                    "format": "^v(0|[1-9][0-9]*)([.](0|[1-9][0-9]*))?$",
                    "tag": "true|false|optional",
                    "worktree": false
                }
            },
            "release": {
                "release": {
                    "branchedFrom": "dev",
                    "integrateInto": "master",
                    "upstreamStrategy": "ff",
                    "downstreamStrategy": "rebase",
                    "prefix": "release",
                    "format": "^v(0|[1-9][0-9]*)([.](0|[1-9][0-9]*))?$",
                    "tag": "true|false|optional",
                    "worktree": false
                }
            },
            "topic": {
                "feature": {
                    "branchedFrom": "dev|release/vX|support/vX",
                    "integrateInto": "dev|release/vX|support/vX",
                    "upstreamStrategy": "ff",
                    "downstreamStrategy": "rebase",
                    "prefix": "feature",
                    "format": "^[a-z][a-z0-9]*([-_][a-z0-9]+)*$",
                    "tag": "true|false|optional",
                    "defaultVersionBump": "minor",
                    "worktree": true
                },
                "bugfix": {
                    "branchedFrom": "dev|release/vX|support/vX",
                    "integrateInto": "dev|release/vX|support/vX",
                    "upstreamStrategy": "ff",
                    "downstreamStrategy": "rebase",
                    "prefix": "bugfix",
                    "format": "^[a-z][a-z0-9]*([-_][a-z0-9]+)*$",
                    "tag": "true|false|optional",
                    "defaultVersionBump": "patch",
                    "worktree": true
                },
                "doc": {
                    "branchedFrom": "dev|release/vX|support/vX",
                    "integrateInto": "dev|release/vX|support/vX",
                    "upstreamStrategy": "ff",
                    "downstreamStrategy": "rebase",
                    "prefix": "doc",
                    "format": "^[a-z][a-z0-9]*([-_][a-z0-9]+)*$",
                    "tag": "true|false|optional",
                    "defaultVersionBump": "patch",
                    "worktree": true
                },
                "chore": {
                    "branchedFrom": "dev|release/vX|support/vX",
                    "integrateInto": "dev|release/vX|support/vX",
                    "upstreamStrategy": "ff",
                    "downstreamStrategy": "rebase",
                    "prefix": "chore",
                    "format": "^[a-z][a-z0-9]*([-_][a-z0-9]+)*$",
                    "tag": "true|false|optional",
                    "defaultVersionBump": "patch",
                    "worktree": true
                },
                "test": {
                    "branchedFrom": "dev|release/vX|support/vX",
                    "integrateInto": "dev|release/vX|support/vX",
                    "upstreamStrategy": "ff",
                    "downstreamStrategy": "rebase",
                    "prefix": "test",
                    "format": "^[a-z][a-z0-9]*([-_][a-z0-9]+)*$",
                    "tag": "true|false|optional",
                    "defaultVersionBump": "patch",
                    "worktree": true
                },
                "ci": {
                    "branchedFrom": "dev|release/vX|support/vX",
                    "integrateInto": "dev|release/vX|support/vX",
                    "upstreamStrategy": "ff",
                    "downstreamStrategy": "rebase",
                    "prefix": "ci",
                    "format": "^[a-z][a-z0-9]*([-_][a-z0-9]+)*$",
                    "tag": "true|false|optional",
                    "defaultVersionBump": "patch",
                    "worktree": true
                },
                "nfr": {
                    "branchedFrom": "dev|release/vX|support/vX",
                    "integrateInto": "dev|release/vX|support/vX",
                    "upstreamStrategy": "ff",
                    "downstreamStrategy": "rebase",
                    "prefix": "nfr",
                    "format": "^[a-z][a-z0-9]*([-_][a-z0-9]+)*$",
                    "tag": "true|false|optional",
                    "defaultVersionBump": "patch",
                    "worktree": true
                },
                "refactor": {
                    "branchedFrom": "dev|release/vX|support/vX",
                    "integrateInto": "dev|release/vX|support/vX",
                    "upstreamStrategy": "ff",
                    "downstreamStrategy": "rebase",
                    "prefix": "refactor",
                    "format": "^[a-z][a-z0-9]*([-_][a-z0-9]+)*$",
                    "tag": "true|false|optional",
                    "defaultVersionBump": "patch",
                    "worktree": true
                }
            }
        }
    }
}
```

`upstreamStrategy` and `downstreamStrategy` are `ff` or `rebase`; no merge commits.

A value written as `env:KEY` is read from the `.env` file, under `KEY`.

## Configuration Priority

1. Configuration can be mentioned through the following means:

   a. Runtime file - Environment variable - \<NAMESPACE\>__RUNTIME_CONFIG, mentioned in #c or #d

   b. .env file in the repo root 

   c. .git/config 
   
   d. .config/vibeflow.json or .vibeflow.json - Only one of two. Both is an error.

   e. ~/.config/vibeflow.json: a <namespace> prefixed set of configurations.
   
   f. Default configuration in code

2. #f is base, and can be overridden by #e, then by #d, then by #c, then by #b and finally by #a.
3. #c or #d does not provide a name space, then #a and #e are noop.
