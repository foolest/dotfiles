return {
	"nvim-treesitter/nvim-treesitter",
	build = ":TSUpdate",
	config = function () 
		local configs = require("nvim-treesitter.configs")

		configs.setup({
			ensure_installed = {"c", "lua", "vim", "vimdoc", "markdown", "markdown_inline", "nix"},
			sync_install = false,
			highlight = {
				enable = true,
				disable = { "lua", "c" },
			},
			indent = { enable = false, },
		})
	end
}
