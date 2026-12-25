module FlairGg
  # Most FLAIR-GG bank services have a Jupyter notebook in FLAIR-GG-Analytics
  # showing how their data is usually presented. A tool's description can
  # point the agent at it (raw .ipynb JSON, readable as content, not the
  # JupyterLite viewer, which is an HTML app). Moved from the VP's
  # RawServiceTypeCall.build_description.
  module ReferenceNotebooks
    BASE_URL = 'https://raw.githubusercontent.com/wilkinsonlab/FLAIR-GG-Analytics/main/content/FLAIR-GG/'.freeze

    HINT = <<~HINT.freeze
      Reference implementation: %<url>s - the Jupyter notebook this data is
      normally analyzed in. This tool does not return notebook content -
      fetch the notebook separately to see how this data is usually
      presented (labels, ordering, chart or map types) and follow that
      rather than inventing your own, except where this tool's description
      above says otherwise.

      Reading the notebook is optional. If you cannot read it, do not look
      for another way around your limits: present the data plainly and do
      not invent a layout or values.
    HINT

    # @param filename [String] e.g. 'iucn_categorization.ipynb'
    # @return [String] the hint paragraph naming that notebook's raw URL
    def self.hint(filename)
      format(HINT, url: BASE_URL + filename).strip
    end
  end
end
