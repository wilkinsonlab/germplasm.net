require_relative '../core/tool'
require_relative 'client'

module Wfo
  module Tools
    # Maps plant names to World Flora Online ({Client}). Same name,
    # wording and output as the FLAIR-GG VP's tool (VP 0.4.8).
    class WfoNameMatch < Mcp::Tool
      tool_name 'wfo_name_match'
      title 'World Flora Online name matching'
      summary 'Gets World Flora Online (WFO) taxon IDs for a list of plant scientific names. ' \
              'Use only when WFO IDs are required.'

      description <<~TEXT
        Returns one best-guess WFO ID and accepted WFO name per input, plus low-confidence alternatives where WFO is unsure. Use this tool only when WFO taxon IDs are required: the user asks for WFO IDs or a mapping to WFO, or brings a list of plant names from another source (another database, an old checklist, a different taxonomy) that must be converted to WFO taxonomy before it can be used with the other tools. Do not call it merely because a plant name appears in a question, to check spelling, or as a routine step before other tools: they take plain scientific names and need no WFO ID.

        Send the whole list in one call. A WFO ID (wfo-0000291202) or WFO URI is looked up directly and returns its name and accepted name. Only scientific names and WFO IDs are understood: other identifiers (GBIF keys, NCBI taxids, IPNI IDs) are not.

        Returns {"source", "classification", "results": [...]}, one result per input, in input order. Each result has:
        - input: what was sent.
        - confidence: high (WFO matched it exactly, or every candidate leads to the same accepted taxon), medium (WFO corrected the spelling, or several WFO names share this spelling and the accepted one was chosen), low (no WFO match; the closest-looking candidate was chosen), none (nothing found).
        - note: why, in plain words. Pass it on to the user whenever confidence is not high.
        - best_guess: {wfo_id, uri, name, name_with_authors, rank, role, accepted}. role is accepted, synonym or unplaced. accepted is the currently accepted WFO name for this taxon ({wfo_id, uri, name, name_with_authors, rank}), the same as best_guess itself when role is accepted, null when WFO places it nowhere. null when confidence is none.
        - low_confidence_alternatives: other WFO names the input may have meant, same shape as best_guess. These are only low-confidence possibilities, not matches: never treat one as the answer on your own. Show them to the user when confidence is medium or low and let the user decide which, if any, is meant.

        Report the mapping back as a table (input, WFO name, accepted name, confidence) and stop. Do not pass the results to another tool unless the user asks. If the user then wants to search the banks, the accepted name without authors (best_guess.accepted.name) is the name to search for; if that finds nothing, the matched name (best_guess.name) is worth trying, since a bank may hold the taxon under a synonym.
      TEXT

      param :names, required: true, type: 'array', items: { type: 'string' }, minItems: 1,
                    maxItems: Client::MAX_NAMES,
                    description: 'Plant scientific names, with or without authors, or WFO IDs/URIs, ' \
                                 "one per item, up to #{Client::MAX_NAMES}. " \
                                 'e.g. ["Quercus ilex L.", "Narcisus bujei", "Lavandula sp.", "wfo-0000291202"]'

      example 'Two names, one misspelt', names: ['Quercus ilex L.', 'Narcisus bujei']

      def self.run(args)
        Client.match(args['names'])
      rescue ArgumentError => e
        raise Mcp::ToolError, e.message
      rescue Http::Error => e
        raise Mcp::SourceError, "World Flora Online is not answering properly (#{e.message}). Try again later."
      end
    end
  end
end
