const IndeterminateCheckbox = {
  mounted() {
    this.sync()
  },

  updated() {
    this.sync()
  },

  sync() {
    this.el.indeterminate = this.el.dataset.indeterminate === "true"
  },
}

export default IndeterminateCheckbox
