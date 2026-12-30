# Nixvim (Neovim): editor options, keymaps, gruvbox theme, LSP and formatters.
{
  config,
  pkgs,
  inputs,
  ...
}:

{
  programs.nixvim = {
    enable = true;
    nixpkgs.source = inputs.nixpkgs;
    defaultEditor = true;
    viAlias = true;
    vimAlias = true;

    globals = {
      mapleader = " ";
      maplocalleader = " ";
    };

    opts = {
      number = true;
      relativenumber = true;
      wrap = true;
      cursorline = true;
      termguicolors = true;
      expandtab = true;
      shiftwidth = 2;
      tabstop = 2;
      smartindent = true;
      ignorecase = true;
      smartcase = true;
      incsearch = true;
      hlsearch = true;
      splitbelow = true;
      splitright = true;
      scrolloff = 8;
      updatetime = 50;
      undofile = true;
      # Absolute XDG state path (Neovim's default undo location), not a
      # relative one: relative `undodir` resolves against Neovim's
      # current working directory, so ".config/nvim/undodir" created a
      # fresh .config/nvim/undodir tree in every directory Neovim was
      # launched from. Neovim creates this directory on first use.
      undodir = "${config.xdg.stateHome}/nvim/undo";
      signcolumn = "yes";
      listchars = {
        eol = "$";
        trail = "*";
        tab = "  ";
      };
      list = true;
    };

    # Authentic gruvbox instead of Stylix's base16 mapping, which paints code red.
    colorschemes.gruvbox = {
      enable = true;
      settings.contrast = "medium";
    };

    keymaps = [
      {
        mode = "v";
        key = "J";
        action = ":m '>+1<CR>gv=gv";
        options.desc = "Move selection down";
      }
      {
        mode = "v";
        key = "K";
        action = ":m '<-2<CR>gv=gv";
        options.desc = "Move selection up";
      }
      {
        mode = [
          "n"
          "v"
        ];
        key = "<leader>y";
        action = "\"+y";
        options.desc = "Yank to system clipboard";
      }
      {
        mode = "n";
        key = "<leader>Y";
        action = "\"+Y";
        options.desc = "Yank line to system clipboard";
      }
      {
        mode = "n";
        key = "<leader>s";
        action = ":%s/\\<<C-r><C-w>\\>/<C-r><C-w>/gI<Left><Left><Left>";
        options.desc = "Replace word under cursor";
      }
      {
        mode = "n";
        key = "<leader>pv";
        action = "<cmd>Ex<CR>";
        options.desc = "Open file explorer (netrw)";
      }
    ];
    # Tasks file (Super+J, mango.nix): <leader>tt and <leader><leader>
    # (Space+Space; both buffer-local to tasks.md) toggle the checkbox
    # line/selection, and saving stamps ISO dates — every
    # task gets `· created YYYY-MM-DD`, checked ones also get
    # `· done YYYY-MM-DD` (removed again when reopened); a manually added
    # `· due YYYY-MM-DD` (red, set via <leader>d) puts the task in the
    # With-due-date section, sorted most-urgent-first on save; completed
    # tasks collect in a Completed section at the bottom. All of this
    # is plain-text Lua on the raw Markdown; no render plugin is
    # involved. Scoped to the tasks
    # file (the same xdg.userDirs path the Mango launcher opens) so
    # other Markdown is untouched. Note: tasks predating this feature
    # get stamped with the date of their first save after it lands.
    extraConfigLua = ''
      local tasks_path = "${config.xdg.userDirs.documents}/tasks.md"
      local date_pat = "%d%d%d%d%-%d%d%-%d%d"

      -- Normalize a task line's stamps to canonical order
      -- (created, due, done) regardless of how they were entered:
      -- strip existing stamps, then re-append in order, preserving
      -- the first-seen created/due/done dates. `done` only while
      -- checked; missing created/done default to today.
      local function stamp(line)
        local today = os.date("%Y-%m-%d")
        local created = line:match("· created (%d%d%d%d%-%d%d%-%d%d)") or today
        local due = line:match("· due (%d%d%d%d%-%d%d%-%d%d)")
        local text = line:gsub(" · created " .. date_pat, "")
        text = text:gsub(" · due " .. date_pat, "")
        text = text:gsub(" · done " .. date_pat, "")
        text = text:gsub("%s+$", "")
        local out = text .. " · created " .. created
        if due then
          out = out .. " · due " .. due
        end
        if line:match("^%s*[-*+] %[[xX]%]") then
          local done = line:match("· done (%d%d%d%d%-%d%d%-%d%d)") or today
          out = out .. " · done " .. done
        end
        return out
      end

      local function toggle_line(line)
        local prefix, state, rest = line:match("^(%s*[-*+] %[)([ xX])(%].*)$")
        if not state then return line end
        local new_state = (state == " ") and "x" or " "
        return stamp(prefix .. new_state .. rest)
      end

      local function current_range()
        local mode = vim.api.nvim_get_mode().mode
        local first, last
        if mode == "n" then
          first = vim.fn.line(".")
          last = first
        else
          first = math.min(vim.fn.getpos("v")[2], vim.fn.line("."))
          last = math.max(vim.fn.getpos("v")[2], vim.fn.line("."))
        end
        return first, last, mode
      end

      local function toggle_task()
        local bufnr = vim.api.nvim_get_current_buf()
        if vim.api.nvim_buf_get_name(bufnr) ~= tasks_path then return end
        local first, last, mode = current_range()
        local lines = vim.api.nvim_buf_get_lines(bufnr, first - 1, last, false)
        for i, line in ipairs(lines) do
          lines[i] = toggle_line(line)
        end
        vim.api.nvim_buf_set_lines(bufnr, first - 1, last, false, lines)
        if mode ~= "n" then
          vim.api.nvim_feedkeys(vim.api.nvim_replace_termcodes("<Esc>", true, false, true), "n", false)
        end
      end

      -- Space+d (<leader>d): prompt for a due date and stamp it on the
      -- current line/selection; empty input removes the due stamp.
      -- The task moves sections on the next save.
      local function set_due_date()
        local bufnr = vim.api.nvim_get_current_buf()
        if vim.api.nvim_buf_get_name(bufnr) ~= tasks_path then return end
        local first, last, mode = current_range()
        local lines = vim.api.nvim_buf_get_lines(bufnr, first - 1, last, false)
        local has_task, current = false, ""
        for _, line in ipairs(lines) do
          if line:match("^%s*[-*+] %[[ xX]%]") then
            has_task = true
            if current == "" then
              current = line:match("· due (%d%d%d%d%-%d%d%-%d%d)") or ""
            end
          end
        end
        if not has_task then return end

        vim.ui.input({
          prompt = "due date (YYYY-MM-DD, empty removes): ",
          default = current,
        }, function(input)
          if input == nil then return end
          input = vim.trim(input)
          if input ~= "" then
            local _, mo, dy = input:match("^(%d%d%d%d)-(%d%d)-(%d%d)$")
            if not mo or tonumber(mo) < 1 or tonumber(mo) > 12 or tonumber(dy) < 1 or tonumber(dy) > 31 then
              vim.notify("due date must be YYYY-MM-DD (got: " .. input .. ")", vim.log.levels.WARN)
              return
            end
          end
          for i, line in ipairs(lines) do
            if line:match("^%s*[-*+] %[[ xX]%]") then
              local new = line:gsub("%s+$", ""):gsub(" · due " .. date_pat, "")
              if input ~= "" then
                new = new .. " · due " .. input
              end
              lines[i] = new
            end
          end
          vim.api.nvim_buf_set_lines(bufnr, first - 1, last, false, lines)
          if mode ~= "n" then
            vim.api.nvim_feedkeys(vim.api.nvim_replace_termcodes("<Esc>", true, false, true), "n", false)
          end
        end)
      end

      -- All task keys are buffer-local to tasks.md only: elsewhere
      -- Space keeps its default meanings (move right, and <leader>d
      -- as a prefix), so these must not be global mappings.
      vim.api.nvim_create_autocmd("BufEnter", {
        desc = "Toggle and due-date keys in tasks.md",
        callback = function(args)
          if vim.api.nvim_buf_get_name(args.buf) ~= tasks_path then return end
          vim.keymap.set({ "n", "v" }, "<leader>tt", toggle_task, {
            buffer = args.buf,
            desc = "Toggle task checkbox",
          })
          vim.keymap.set({ "n", "v" }, "<leader><leader>", toggle_task, {
            buffer = args.buf,
            desc = "Toggle task checkbox",
          })
          vim.keymap.set({ "n", "v" }, "<leader>d", set_due_date, {
            buffer = args.buf,
            desc = "Set or clear due date",
          })
        end,
      })

      -- Split top-level tasks into sections on save: open due tasks
      -- first (most urgent on top), then open no-due tasks in their
      -- existing order, then all completed tasks (newest done first)
      -- in a Completed section at the bottom. A unit is a top-level
      -- checklist line plus its indented continuations/sub-tasks.
      -- Non-task lines before the sections (title, comments, notes)
      -- stay at the top; stray non-task lines inside a section are
      -- kept at the end of the file. The headings are managed — don't
      -- rename them.
      local due_heading = "## With due date"
      local nodue_heading = "## Without due date"
      local completed_heading = "## Completed"

      local function reorganize(lines)
        local preamble, other, units = {}, {}, {}
        local seen_section = false
        local i, n = 1, #lines
        while i <= n do
          local line = lines[i]
          local trimmed = vim.trim(line)
          if trimmed == due_heading or trimmed == nodue_heading or trimmed == completed_heading then
            seen_section = true
            i = i + 1
          elseif line:match("^[-*+] %[[ xX]%]") then
            local unit = { line }
            i = i + 1
            while i <= n and lines[i]:match("^%s+%S") do
              unit[#unit + 1] = lines[i]
              i = i + 1
            end
            units[#units + 1] = unit
          elseif not seen_section then
            preamble[#preamble + 1] = line
            i = i + 1
          else
            other[#other + 1] = line
            i = i + 1
          end
        end
        while #preamble > 0 and preamble[#preamble]:match("^%s*$") do
          preamble[#preamble] = nil
        end
        while #other > 0 and other[1]:match("^%s*$") do
          table.remove(other, 1)
        end
        while #other > 0 and other[#other]:match("^%s*$") do
          other[#other] = nil
        end

        local due, nodue, completed = {}, {}, {}
        for idx, unit in ipairs(units) do
          if unit[1]:match("^[-*+] %[[xX]%]") then
            completed[#completed + 1] = {
              unit = unit,
              done = unit[1]:match("· done (%d%d%d%d%-%d%d%-%d%d)") or "",
              idx = idx,
            }
          else
            local due_date = unit[1]:match("· due (%d%d%d%d%-%d%d%-%d%d)")
            if due_date then
              due[#due + 1] = { unit = unit, due = due_date, idx = idx }
            else
              nodue[#nodue + 1] = unit
            end
          end
        end
        table.sort(due, function(a, b)
          if a.due ~= b.due then return a.due < b.due end
          return a.idx < b.idx
        end)
        table.sort(completed, function(a, b)
          if a.done ~= b.done then return a.done > b.done end
          return a.idx < b.idx
        end)

        local out = {}
        for _, l in ipairs(preamble) do
          out[#out + 1] = l
        end
        if #out > 0 then
          out[#out + 1] = ""
        end
        out[#out + 1] = due_heading
        out[#out + 1] = ""
        for _, d in ipairs(due) do
          for _, l in ipairs(d.unit) do
            out[#out + 1] = l
          end
        end
        if #due > 0 then
          out[#out + 1] = ""
        end
        out[#out + 1] = nodue_heading
        out[#out + 1] = ""
        for _, u in ipairs(nodue) do
          for _, l in ipairs(u) do
            out[#out + 1] = l
          end
        end
        if #nodue > 0 then
          out[#out + 1] = ""
        end
        out[#out + 1] = completed_heading
        out[#out + 1] = ""
        for _, c in ipairs(completed) do
          for _, l in ipairs(c.unit) do
            out[#out + 1] = l
          end
        end
        if #other > 0 then
          if out[#out] ~= "" then
            out[#out + 1] = ""
          end
          for _, l in ipairs(other) do
            out[#out + 1] = l
          end
        end
        return out
      end

      vim.api.nvim_create_autocmd("BufWritePre", {
        desc = "Stamp dates; sort tasks.md into due/no-due/completed sections",
        callback = function(args)
          if vim.api.nvim_buf_get_name(args.buf) ~= tasks_path then return end
          local lines = vim.api.nvim_buf_get_lines(args.buf, 0, -1, false)
          local changed = false
          for i, line in ipairs(lines) do
            if line:match("^%s*[-*+] %[[ xX]%]") then
              local stamped = stamp(line)
              if stamped ~= line then
                lines[i] = stamped
                changed = true
              end
            end
          end
          local reorganized = reorganize(lines)
          if changed or table.concat(reorganized, "\n") ~= table.concat(lines, "\n") then
            vim.api.nvim_buf_set_lines(args.buf, 0, -1, false, reorganized)
          end
        end,
      })

      -- Colour the date stamps as metadata so they stand apart from the
      -- task text: created in dim comment grey, done in diagnostic
      -- green, due in diagnostic red.
      local stamps_ns = vim.api.nvim_create_namespace("tasks_stamps")

      local function set_stamp_hls()
        vim.api.nvim_set_hl(0, "TasksCreatedStamp", { link = "Comment" })
        vim.api.nvim_set_hl(0, "TasksDoneStamp", { link = "DiagnosticOk" })
        vim.api.nvim_set_hl(0, "TasksDueStamp", { link = "DiagnosticError" })
      end
      set_stamp_hls()
      vim.api.nvim_create_autocmd("ColorScheme", {
        desc = "Reapply tasks.md date stamp highlights",
        callback = set_stamp_hls,
      })

      local function highlight_stamps(bufnr)
        vim.api.nvim_buf_clear_namespace(bufnr, stamps_ns, 0, -1)
        local lines = vim.api.nvim_buf_get_lines(bufnr, 0, -1, false)
        for i, line in ipairs(lines) do
          for _, spec in ipairs({
            { "· created " .. date_pat, "TasksCreatedStamp" },
            { "· done " .. date_pat, "TasksDoneStamp" },
            { "· due " .. date_pat, "TasksDueStamp" },
          }) do
            local s, e = line:find(spec[1])
            if s then
              vim.api.nvim_buf_set_extmark(bufnr, stamps_ns, i - 1, s - 1, {
                end_col = e,
                hl_group = spec[2],
                priority = 10000,
              })
            end
          end
        end
      end

      vim.api.nvim_create_autocmd(
        { "BufEnter", "TextChanged", "InsertLeave", "BufWritePost" },
        {
          desc = "Highlight date stamps in tasks.md",
          callback = function(args)
            if vim.api.nvim_buf_get_name(args.buf) ~= tasks_path then return end
            highlight_stamps(args.buf)
          end,
        }
      )
    '';

    extraPackages = with pkgs; [
      nixfmt
      statix
      deadnix
    ];

    plugins = {
      telescope = {
        enable = true;

        keymaps = {
          "<leader>pf" = {
            action = "find_files";
            options.desc = "Find files";
          };
          "<leader>ps" = {
            action = "live_grep";
            options.desc = "Live grep";
          };
        };
      };

      treesitter = {
        enable = true;
        nixGrammars = true;
        grammarPackages = with pkgs.vimPlugins.nvim-treesitter.builtGrammars; [
          nix
          lua
          bash
          # Markdown syntax highlighting (tasks.md and other .md files).
          markdown
          markdown_inline
        ];
        settings = {
          highlight.enable = true;
          indent.enable = true;
        };
      };

      lsp = {
        enable = true;
        servers = {
          nil_ls.enable = true;
        };
      };

      conform-nvim = {
        enable = true;
        settings = {
          format_on_save = {
            timeout_ms = 500;
            lsp_format = "fallback";
          };
          formatters_by_filetype = {
            nix = [ "nixfmt" ];
          };
        };
      };
    };
  };
}
