{
  inputs,
  username,
  homeDirectory,
  config,
  lib,
  pkgs,
  ...
}:

let
  personalFile = "${homeDirectory}/.config/personal.nix";
  gitHooksPath = "~/.config/git/hooks";
  gitHooksWrapper = pkgs.writeShellScript "git-hooks-wrapper" ''
    GIT="$1"; shift
    case "$1" in
      commit|merge|push|pull|checkout|switch|rebase|am|cherry-pick|revert)
        export GIT_CONFIG_PARAMETERS="'core.hooksPath=${gitHooksPath}'"
        ;;
    esac
    exec "$GIT" "$@"
  '';
  isDarwin = pkgs.stdenv.hostPlatform.isDarwin;
  isTermux =
    !isDarwin
    && pkgs.stdenv.hostPlatform.isAarch64
    && !config.systemd.user.enable
    && !config.targets.genericLinux.gpu.enable;
  hmName = if isDarwin then "mac" else "${username}@${if isTermux then "android" else "linux"}";
  hmTarget =
    if isDarwin then
      "darwinConfigurations.${hmName}.system"
    else
      ''homeConfigurations."${hmName}".activationPackage'';
  hmSwitch =
    if isDarwin then
      ''darwin-rebuild switch --sudo --impure --flake "$HOME/.config/home-manager#${hmName}"''
    else
      ''NIXPKGS_ALLOW_UNFREE=1 home-manager switch --impure --flake "$HOME/.config/home-manager#${hmName}"'';
  claudeStatusLine = pkgs.writeShellScript "claude-statusline" ''
    # Format: █░░░░░░░░░ 18%/200k | branch | dirname | Model
    IFS= read -r -d "" json_input || true

    current_dir=""
    if [[ "$json_input" =~ \"workspace\"[^}]*\"current_dir\"[[:space:]]*:[[:space:]]*\"([^\"]+)\" ]]; then
      current_dir="''${BASH_REMATCH[1]}"
    fi
    if [[ -z "$current_dir" && "$json_input" =~ \"cwd\"[[:space:]]*:[[:space:]]*\"([^\"]+)\" ]]; then
      current_dir="''${BASH_REMATCH[1]}"
    fi
    [[ -z "$current_dir" ]] && current_dir="$PWD"

    if [[ "$current_dir" == "$HOME" || "$current_dir" == ~* && "''${current_dir#\~}" == "" ]]; then
      dir_name="~"
    else
      dir_name="''${current_dir##*/}"
      [[ -z "$dir_name" ]] && dir_name="/"
    fi

    model_name=""
    if [[ "$json_input" =~ \"model\"[^}]*\"display_name\"[[:space:]]*:[[:space:]]*\"([^\"]+)\" ]]; then
      model_name="''${BASH_REMATCH[1]}"
    fi
    [[ -z "$model_name" ]] && model_name="Claude"

    context_size=0
    context_used=0
    if command -v jq &>/dev/null; then
      context_size=$(echo "$json_input" | jq -r '.context_window.context_window_size // 0' 2>/dev/null)
      context_used=$(echo "$json_input" | jq -r '
        ((.context_window.current_usage.input_tokens // 0)
        + (.context_window.current_usage.cache_creation_input_tokens // 0)
        + (.context_window.current_usage.cache_read_input_tokens // 0))
      ' 2>/dev/null)
      [[ "$context_size" == "null" ]] && context_size=0
      [[ "$context_used" == "null" ]] && context_used=0
    fi

    get_git_branch() {
      local dir="$1"
      [[ "$dir" =~ ^~ ]] && dir="''${dir/#\~/$HOME}"
      local check="$dir"
      while [[ "$check" != "/" ]]; do
        if [[ -f "$check/.git/HEAD" && -r "$check/.git/HEAD" ]]; then
          local hc
          hc=$(<"$check/.git/HEAD")
          if [[ "$hc" =~ ^ref:[[:space:]]*refs/heads/(.+)$ ]]; then
            echo "''${BASH_REMATCH[1]}"
            return 0
          fi
          echo "HEAD"
          return 0
        fi
        check="''${check%/*}"
        [[ -z "$check" ]] && check="/"
      done
    }
    git_branch=$(get_git_branch "$current_dir")

    build_bar() {
      local used=$1 max=$2
      [[ "$max" -eq 0 ]] && return
      local buffer=$(( max * 33 / 1000 ))
      local usable=$(( max - buffer ))
      [[ "$usable" -le 0 ]] && usable=1
      local pct=$(( (used * 100 + usable / 2) / usable ))
      [[ "$pct" -gt 100 ]] && pct=100
      local bar_len=10
      local filled=$(( pct * bar_len / 100 ))
      local empty=$(( bar_len - filled ))
      local bar=""
      for ((i=0; i<filled; i++)); do bar+="█"; done
      for ((i=0; i<empty; i++)); do bar+="░"; done
      local max_display
      if [[ "$max" -ge 1000 ]]; then max_display="$(( max / 1000 ))k"; else max_display="$max"; fi
      echo "$bar ''${pct}%/''${max_display}"
    }

    parts=()
    token_bar=$(build_bar "$context_used" "$context_size")
    [[ -n "$token_bar" ]] && parts+=("$token_bar")
    [[ -n "$git_branch" ]] && parts+=("$git_branch")
    parts+=("$dir_name" "$model_name")

    result=""
    for part in "''${parts[@]}"; do
      [[ -z "$result" ]] && result="$part" || result="$result | $part"
    done
    echo "$result"
  '';
in
{
  imports = lib.optional (builtins.pathExists personalFile) personalFile ++ [
    inputs.criickt-helix.homeModules.default
    (
      { config, ... }:
      {
        programs = {
          direnv = {
            enable = true;
            enableZshIntegration = false;
            nix-direnv.enable = true;
          };
          zsh.initContent = "source ${
            pkgs.runCommandLocal "direnv-hook.zsh" { } ''
              ${lib.getExe config.programs.direnv.package} hook zsh > $out
            ''
          }";
        };
      }
    )
  ];

  nix = lib.mkIf (!isDarwin) {
    package = pkgs.nix;
    settings = {
      use-xdg-base-directories = true;
      experimental-features = [
        "nix-command"
        "flakes"
      ];
    };
  };

  xdg = {
    enable = true;
    localBinInPath = true;
    configFile."curl/.curlrc".text = "proto-default = https\n";
  };

  home = {
    preferXdgDirectories = true;
    sessionVariables = {
      CARGO_HOME = "$HOME/.cache/cargo";
      ANDROID_USER_HOME = "$HOME/.local/share/android";
      GRADLE_USER_HOME = "$HOME/.cache";
      NPM_CONFIG_CACHE = "$HOME/.cache/npm";
      BUILDAH_FORMAT = "docker";
      DOCKER_CONFIG = "$HOME/.config/docker";
      CURL_HOME = "$HOME/.config/curl";
      MANPAGER = "sh -c 'col -bx | bat -l man -p'";
      MANROFFOPT = "-c";
      # Source HM session vars for non-interactive bash scripts (#!/bin/bash)
      BASH_ENV = "${config.home.profileDirectory}/etc/profile.d/hm-session-vars.sh";
    };
    shellAliases = {
      hmu = lib.mkDefault hmSwitch;
      g = "git";
      dinit = ''devenv init && printf '%s\n' '#!/usr/bin/env bash' 'export DIRENV_WARN_TIMEOUT=20s' 'eval "$(devenv direnvrc)"' 'use devenv' > .envrc && direnv allow'';
    };
    packages =
      with pkgs;
      [
        age
        ffmpeg-headless
        gibo
        git-xet
        jaq
        (pkgs.writeShellScriptBin "jq" ''exec jaq "$@"'')
        jless
        pv
        libqalculate
        ffsend
        qrcp
        tlrc
        tree
        watchexec
        weave
        witr
      ]
      ++ lib.optionals (!isTermux && !isDarwin) [ podman-compose ];
  };

  services = lib.mkIf (!isDarwin) {
    podman = lib.mkIf (!isTermux) {
      enable = true;
      settings.storage.storage.options.overlay.ignore_chown_errors = "true";
    };
  };

  programs = {
    home-manager.enable = true;
    nix-index-database.comma.enable = true;
    bat = {
      enable = true;
      extraPackages = with pkgs.bat-extras; [
        batman
        batgrep
        batdiff
      ];
    };
    moor = {
      enable = true;
      options = {
        no-linenumbers = true;
        quit-if-one-screen = true;
      };
    };
    devenv = {
      enable = true;
      # auto-activation hook would compete with direnv `use devenv`
      enableZshIntegration = false;
      enableBashIntegration = false;
    };
    ec = {
      enable = true;
      enableGitIntegration = true;
    };
    fd.enable = true;
    ripgrep.enable = true;
    # pulls pandoc + full ffmpeg
    ripgrep-all.enable = !isTermux;
    claude-code = {
      enable = true;
      mutableSettings = true;
      settings = {
        statusLine = {
          type = "command";
          command = "${claudeStatusLine}";
        };
        attribution = {
          commit = "";
          pr = "";
        };
        permissions.allow = [
          "WebSearch"
          "WebFetch"
        ];
        cleanupPeriodDays = 365;
        autoCompactEnabled = false;
      };
      # package = pkgs.claude-code.overrideAttrs (old: rec {
      #   version = "2.0.64";
      #   src = pkgs.fetchurl {
      #     url = "https://registry.npmjs.org/@anthropic-ai/claude-code/-/claude-code-${version}.tgz";
      #     hash = "sha256-H75i1x580KdlVjKH9V6a2FvPqoREK004CQAlB3t6rZ0=";
      #   };
      #   packageLock = pkgs.fetchurl {
      #     url = "https://raw.githubusercontent.com/NixOS/nixpkgs/d81147f1f1f508c6a62b7182b991aa1500e48cbe/pkgs/by-name/cl/claude-code/package-lock.json";
      #     hash = "sha256-u3zwMA/I/Np/DD2JDZyoKqByx+gP6c3EZvc+v+c42xA=";
      #   };
      #   npmDepsHash = "sha256-x1YerDQP1+kNS+mdIqSAE1e81fsd855KdJM+VBxaUBQ=";
      #   npmDeps = pkgs.fetchNpmDeps {
      #     inherit src;
      #     name = "${old.pname}-${version}-npm-deps";
      #     hash = npmDepsHash;
      #     postPatch = ''
      #       cp ${packageLock} package-lock.json
      #     '';
      #   };
      #   postPatch = ''
      #     cp ${packageLock} package-lock.json
      #     substituteInPlace cli.js \
      #       --replace-warn '#!/bin/bash' '#!/usr/bin/env bash'
      #   '';
      # });
    };
    delta = {
      enable = true;
      enableGitIntegration = true;
      options = {
        side-by-side = !isTermux;
        hyperlinks = true;
      };
    };
    fzf = {
      enable = true;
      # keep the patched eval in zshConfig instead
      enableZshIntegration = false;
      fileWidget.options = [ "--preview 'bat --color=always --style=numbers --line-range=:300 {}'" ];
    };
    git = {
      enable = true;
      package = pkgs.symlinkJoin {
        name = "git-with-hooks";
        paths = [ pkgs.git ];
        postBuild = ''
          rm $out/bin/git
          ln -s ${pkgs.writeShellScript "git-wrapper" ''
            exec ${gitHooksWrapper} ${pkgs.git}/bin/git "$@"
          ''} $out/bin/git
        '';
      };
      ignores = [
        "*.env"
        "/env/"
        ".devenv*"
        ".direnv/"
        ".devcontainer/"
        ".pre-commit-config.yaml"
      ];
      lfs.enable = true;
      attributes = [ "* merge=weave" ];
      settings = {
        user = {
          email = lib.mkDefault "johndoe@example.com";
          name = lib.mkDefault "John Doe";
        };
        column.ui = "auto";
        branch.sort = "-committerdate";
        tag.sort = "version:refname";
        init.defaultBranch = "main";
        diff = {
          algorithm = "histogram";
          colorMoved = "zebra";
          colorMovedWS = "allow-indentation-change";
          mnemonicPrefix = true;
          renames = true;
        };
        push = {
          default = "simple";
          autoSetupRemote = true;
          followTags = true;
        };
        fetch = {
          prune = true;
          pruneTags = true;
          all = true;
          writeCommitGraph = true;
        };
        transfer.fsckObjects = true;
        lfs."customtransfer.xet" = {
          path = "git-xet";
          args = "transfer";
          concurrent = true;
        };
        help.autocorrect = "prompt";
        commit.verbose = true;
        rerere = {
          enabled = true;
          autoupdate = true;
        };
        merge = {
          conflictStyle = "zdiff3";
          weave = {
            name = "Entity-level semantic merge";
            driver = "${pkgs.weave}/bin/weave-driver %O %A %B %L %P";
          };
        };
        rebase = {
          autoSquash = true;
          autoStash = true;
          updateRefs = true;
        };
      };
      includes = [ ];
    };
    gitui.enable = true;
    ssh = {
      enable = true;
      enableDefaultConfig = false;
      settings."*" = {
        AddKeysToAgent = "yes";
        IdentitiesOnly = true;
        HashKnownHosts = true;
        PreferredAuthentications = "publickey";
        StrictHostKeyChecking = "accept-new";
      };
    };
    criickt.helix = {
      enable = true;
      defaultEditor = true;
      settings = {
        editor = {
          auto-format = true;
          auto-save.after-delay = {
            enable = true;
            timeout = 60000;
          };
          bufferline = "multiple";
          cursor-shape = {
            insert = "bar";
            normal = "block";
            select = "underline";
          };
          soft-wrap.enable = true;
          trim-trailing-whitespace = true;
          trim-final-newlines = true;
        };
        keys = {
          normal = {
            "C-s" = ":w";
            "A-e" = "insert_mode";
            "A-tab" = ":buffer-next";
          };
          insert = {
            "C-s" = ":w";
            "A-e" = "normal_mode";
            "A-tab" = ":buffer-next";
          };
          select."A-tab" = ":buffer-next";
        };
      };
      themes.eva01 = ./helix/eva01.toml;
      languages.language = [
        {
          name = "nix";
          auto-format = true;
          formatter.command = "${pkgs.nixfmt}/bin/nixfmt";
        }
        {
          name = "json";
          formatter.command = "${pkgs.jaq}/bin/jaq";
        }
      ];
    };
    yazi = {
      enable = true;
      shellWrapperName = "y";
      enableZshIntegration = true;
      plugins.piper = pkgs.yaziPlugins.piper;
      settings = {
        mgr.show_hidden = true;
        plugin.prepend_previewers =
          map
            (mime: {
              inherit mime;
              run = ''piper -- bat -p --color=always "$1"'';
            })
            [
              "text/*"
              "*/{xml,javascript,wine-extension-ini}"
              "application/{json,ndjson}"
            ];
        open.prepend_rules = [
          {
            mime = "text/*";
            use = [
              "edit"
              "open"
              "reveal"
            ];
          }
        ];
      };
      initLua = ''
        local function fmt_time(t)
        	if not t or t == 0 then
        		return "-"
        	end
        	return os.date("%Y.%m.%d %H:%M", math.floor(t))
        end

        Status:children_add(function()
        	local h = cx.active.current.hovered
        	if not h or ya.target_family() ~= "unix" then
        		return ""
        	end

        	return ui.Line {
        		ui.Span("M " .. fmt_time(h.cha.mtime)):fg("blue"),
        		" ",
        		ui.Span("B " .. fmt_time(h.cha.btime)):fg("blue"),
        		" ",
        		ui.Span(ya.user_name(h.cha.uid) or tostring(h.cha.uid)):fg("magenta"),
        		":",
        		ui.Span(ya.group_name(h.cha.gid) or tostring(h.cha.gid)):fg("magenta"),
        		" ",
        	}
        end, 500, Status.RIGHT)

        local durations = {}

        local function fmt_duration(s)
        	s = (s + 0.5) // 1
        	local d = s < 3600 and 1 or 60
        	local f = d == 1 and "%dm%ds" or s < 360000 and "%dh%dm" or "%dh"
        	return (f:format(s // 60 // d, s // d % 60):gsub("%f[%d]0%a", ""))
        end

        ps.sub("video-duration", ui.render)

        Status:children_add(function()
        	local h = cx.active.current.hovered
        	if not (h and (h:mime() or ""):find("^video/")) then
        		return ""
        	end

        	local path, stamp = tostring(h.path), h.cha.len .. "/" .. (h.cha.mtime or 0)
        	local p = durations[path]
        	if not p or p.stamp ~= stamp then
        		p = { stamp = stamp, text = "" }
        		durations[path] = p
        		ya.async(function()
        			local o = Command("ffprobe"):arg({ "-show_entries", "format=duration", path }):output()
        			p.text = fmt_duration(tonumber(o and o.stdout:match("duration=([%d.]+)")) or 0)
        			ps.pub("video-duration", true)
        		end)
        	end
        	return ui.Span(p.text):fg("blue")
        end, 2500, Status.LEFT)
      '';
    };
    zsh = {
      enable = true;
      enableCompletion = false;
      autosuggestion.enable = true;
      dotDir = "${config.xdg.configHome}/zsh";
      envExtra = ''
        # global git hooks
        fpath+=(${config.home.profileDirectory}/share/zsh/site-functions)
        autoload -Uz git
      '';
      localVariables = {
        ZSH_COMPDUMP = "$HOME/.cache/.zcompdump-$HOST";
        ZSH_AUTOSUGGEST_MANUAL_REBIND = "1";
        ZSH_AUTOSUGGEST_USE_ASYNC = "1";
        ZSH_AUTOSUGGEST_BUFFER_MAX_SIZE = "20";
      };
      history = {
        share = false;
        append = true;
        saveNoDups = true;
        ignoreAllDups = true;
        ignoreSpace = true;
        extended = true;
      };
      initContent =
        let
          kardanTheme = lib.mkOrder 500 ''
            autoload -U colors && colors
            setopt PROMPT_SUBST

            function git_prompt_info() {
              local ref dirty=""
              ref=$(git symbolic-ref --short HEAD 2>/dev/null) || return
              git diff --quiet 2>/dev/null || dirty="%{$fg[yellow]%}✗%{$reset_color%}"
              echo "($ref$dirty)"
            }
            ${lib.optionalString isTermux ''
              function _prompt_pwd() {
                local dir="''${PWD/#\/data\/data\/com.termux\/files\/home/$HOME}"
                echo "''${dir/#$HOME/~}"
              }
            ''}
            PROMPT='> '
            RPROMPT='${if isTermux then "$(_prompt_pwd)" else "%~"}$(git_prompt_info) %F{8}%?%f'
          '';
          ctrlzToggle = lib.mkOrder 1400 ''
            function fancy-ctrl-z() {
              if [[ $#BUFFER -eq 0 ]]; then
                BUFFER="fg"
                zle accept-line
              else
                zle push-input
                zle clear-screen
              fi
            }
            zle -N fancy-ctrl-z
            bindkey '^Z' fancy-ctrl-z
          '';
          zshConfig = lib.mkOrder 1500 ''
            export FZF_CTRL_R_OPTS="--with-nth 2.. --nth ..-3"
            __fzf_hist_fmt() {
              awk -v w=$((COLUMNS-3)) '{
                if (match($0, /^[ \t]*[0-9]+\**[ \t]+[^ \t]+[ \t]+/) == 0) { print; next }
                n=$1; d=$2
                cmd=substr($0, RLENGTH+1)
                pad=w-length(cmd)-length(d)-length(n)-2
                if (pad<2) pad=2
                printf "%s  %s%"pad"s%s  %s\n", n, cmd, "", d, n
              }'
            }
            source ${
              pkgs.runCommandLocal "fzf-init.zsh" { } ''
                ${lib.getExe config.programs.fzf.package} --zsh | sed -e '/zmodload/s/perl/perl_off/' -e '/selected/s/fc -rl/fc -rlt "%y-%m-%d"/' -e '/scheme=history/s/FZF_DEFAULT_OPTS/__fzf_hist_fmt | FZF_DEFAULT_OPTS/' > $out
              ''
            }
          '';
        in
        lib.mkMerge [
          kardanTheme
          ctrlzToggle
          zshConfig
        ];
      siteFunctions = {
        gclone = ''gitstrip="''${1#*:}"; gitpath="''${gitstrip%.git}"; git clone "$1" "''${gitpath%.git}"'';
        mkcd = ''mkdir -p "$1" && cd "$1"'';
        tch = ''mkdir -p "$(dirname "$@")" && touch "$@"'';
        git = ''${gitHooksWrapper} "$(whence -p git)" "$@"'';
        # dry-run against nixpkgs-unstable head (or $1), list packages missing from cache
        hmc = ''
          local rev="$1" log
          [[ -n "$rev" ]] || rev=$(curl -fsSL https://channels.nixos.org/nixpkgs-unstable/git-revision) || return
          print "nixpkgs $rev"
          nix flake prefetch "github:NixOS/nixpkgs/$rev" || return
          log=$(mktemp)
          NIXPKGS_ALLOW_UNFREE=1 nix build "$HOME/.config/home-manager#"'${hmTarget}' --impure --dry-run \
            --override-input nixpkgs "github:NixOS/nixpkgs/$rev" >|"$log" 2>&1 || { cat "$log"; rm -f "$log"; return 1 }
          grep -E 'will be (built|fetched)' "$log"
          awk '/will be built/{f=1;next}/will be fetched/{f=0}f' "$log" \
            | sed -E 's|^ +/nix/store/[a-z0-9]{32}-||; s|\.drv$||' \
            | grep -E -- '-[0-9]+(\.[0-9]+)+' | sort
          rm -f "$log"
        '';
        # hmc, pin nixpkgs to the checked rev, update other inputs, hmu
        hmuu = ''
          local flake="$HOME/.config/home-manager" rev="$1"
          [[ -n "$rev" ]] || rev=$(curl -fsSL https://channels.nixos.org/nixpkgs-unstable/git-revision) || return
          hmc "$rev" || return
          read -q "?:: Proceed with upgrade? [y/N] " || { print; return 1 }
          print
          ${pkgs.gnused}/bin/sed -i -E 's|(nixpkgs\.url = "nixpkgs/)[0-9a-f]+|\1'"$rev"'|' "$flake/flake.nix"
          grep -q "nixpkgs/$rev" "$flake/flake.nix" || { print "nixpkgs pin not found in flake.nix"; return 1 }
          nix flake update --flake "$flake" || return
          ${config.home.shellAliases.hmu}
        '';
      };
      prezto = {
        enable = true;
        caseSensitive = false;
        editor = {
          dotExpansion = true;
          keymap = "vi";
        };
        pmodules = [
          "environment"
          "terminal"
          "editor"
          "history"
          "directory"
          "spectrum"
          "utility"
          "history-substring-search"
          "completion"
        ];
      };
    };
    zellij = {
      enable = true;
      enableZshIntegration = false;
    };
  };

  manual = {
    html.enable = true;
    json.enable = true;
  };
}
