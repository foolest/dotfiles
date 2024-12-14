return {
	'nvim-telescope/telescope.nvim', tag = '0.1.8',
	dependencies = { 'nvim-lua/plenary.nvim' },

	keys = {
		{ "<leader>pf", "<cmd>Telescope find_files<cr>", desc = "find files" },
		{ "<C-p>", "<cmd>Telescope git_files<cr>", desc = "git files" },
		{ "<leader>ps", "<cmd>Telescope live_grep<cr>", desc = "find strings" },
	},
}
