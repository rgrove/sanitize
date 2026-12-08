# frozen_string_literal: true

require "crass"

class Sanitize
  class CSS
    # Kinds of tokens (see {FUSING_TOKEN_KINDS}) that need to be separated from
    # a preceding ident-like token, such as an ident or a dimension.
    IDENT_LIKE_FUSING_KINDS = Set[:bad_url, :cdc, :dimension, :function, :ident, :number, :percentage, :url, "-"].freeze

    # Maps the kind of a token (see {#token_kinds}) to the kinds of tokens that,
    # if they immediately followed it, would be tokenized differently than
    # they were originally, as defined in the "Serialization" section of the
    # CSS Syntax spec. Token kinds are Crass token types, except that a `:delim`
    # token's kind is its value.
    #
    # For example, the ident `u` followed by the function token `rl(` would be
    # tokenized as the function token `url(`, and the delims `/` and `*` would
    # be tokenized as the start of a comment.
    #
    # https://drafts.csswg.org/css-syntax/#serialization
    FUSING_TOKEN_KINDS = {
      :at_keyword => IDENT_LIKE_FUSING_KINDS,
      :dimension => IDENT_LIKE_FUSING_KINDS,
      :hash => IDENT_LIKE_FUSING_KINDS,
      :ident => (IDENT_LIKE_FUSING_KINDS + ["("]).freeze,
      :number => Set[:bad_url, :cdc, :dimension, :function, :ident, :number, :percentage, :url, "%"].freeze,
      "#" => IDENT_LIKE_FUSING_KINDS,
      "+" => Set[:dimension, :number, :percentage].freeze,
      "-" => IDENT_LIKE_FUSING_KINDS,
      "." => Set[:dimension, :number, :percentage].freeze,
      "/" => Set["*"].freeze,
      "@" => Set[:bad_url, :cdc, :function, :ident, :url, "-"].freeze,

      # A token that ends with a hex escape, like the ident `u\72`. A hex
      # escape consumes a single whitespace character that follows it, so the
      # whitespace would become part of the token.
      :hex_escape => (IDENT_LIKE_FUSING_KINDS + ["(", :whitespace]).freeze
    }.freeze

    # Matches raw CSS text that ends with a hex escape, like `\72`.
    TRAILING_HEX_ESCAPE = /(?<!\\)(?:\\\\)*\\\h{1,6}\z/

    attr_reader :config

    # -- Class Methods ---------------------------------------------------------

    # Sanitizes inline CSS style properties.
    #
    # This is most useful for sanitizing non-stylesheet fragments of CSS like
    # you would find in the `style` attribute of an HTML element. To sanitize a
    # full CSS stylesheet, use {.stylesheet}.
    #
    # @example
    #   Sanitize::CSS.properties("background: url(foo.png); color: #fff;")
    #
    # @return [String] Sanitized CSS properties.
    def self.properties(css, config = {})
      new(config).properties(css)
    end

    # Sanitizes a full CSS stylesheet.
    #
    # A stylesheet may include selectors, at-rules, and comments. To sanitize
    # only inline style properties such as the contents of an HTML `style`
    # attribute, use {.properties}.
    #
    # @example
    #   css = %[
    #     .foo {
    #       background: url(foo.png);
    #       color: #fff;
    #     }
    #
    #     #bar {
    #       font: 42pt 'Comic Sans MS';
    #     }
    #   ]
    #
    #   Sanitize::CSS.stylesheet(css, Sanitize::Config::RELAXED)
    #
    # @return [String] Sanitized CSS stylesheet.
    def self.stylesheet(css, config = {})
      new(config).stylesheet(css)
    end

    # Sanitizes the given Crass CSS parse tree and all its children, modifying
    # it in place.
    #
    # @example
    #   css = %[
    #     .foo {
    #       background: url(foo.png);
    #       color: #fff;
    #     }
    #
    #     #bar {
    #       font: 42pt 'Comic Sans MS';
    #     }
    #   ]
    #
    #   tree = Crass.parse(css)
    #   Sanitize::CSS.tree!(tree, Sanitize::Config::RELAXED)
    #
    # The tree must be a list of rules, such as the tree returned by
    # `Crass.parse`. To sanitize a list of declarations, such as the contents
    # of an HTML `style` attribute, use {.properties}.
    #
    # @return [Array] Sanitized Crass CSS parse tree.
    def self.tree!(tree, config = {})
      new(config).tree!(tree)
    end

    # -- Instance Methods ------------------------------------------------------

    # Returns a new Sanitize::CSS object initialized with the settings in
    # _config_.
    def initialize(config = {})
      @config = Config.merge(Config::DEFAULT[:css], config[:css] || config)

      @at_rules = Set.new(@config[:at_rules])
      @at_rules_with_properties = Set.new(@config[:at_rules_with_properties])
      @at_rules_with_styles = Set.new(@config[:at_rules_with_styles])
      @import_url_validator = @config[:import_url_validator]

      @parse_options = {
        preserve_comments: @config[:allow_comments],
        preserve_hacks: @config[:allow_hacks]
      }.freeze
    end

    # Sanitizes inline CSS style properties.
    #
    # This is most useful for sanitizing non-stylesheet fragments of CSS like
    # you would find in the `style` attribute of an HTML element. To sanitize a
    # full CSS stylesheet, use {#stylesheet}.
    #
    # @example
    #   scss = Sanitize::CSS.new(Sanitize::Config::RELAXED)
    #   scss.properties("background: url(foo.png); color: #fff;")
    #
    # @return [String] Sanitized CSS properties.
    def properties(css)
      tree = Crass.parse_properties(css, @parse_options)
      sanitize_tree!(tree, declarations: true)
      separate_tokens!(tree)
      Crass::Parser.stringify(tree)
    end

    # Sanitizes a full CSS stylesheet.
    #
    # A stylesheet may include selectors, at-rules, and comments. To sanitize
    # only inline style properties such as the contents of an HTML `style`
    # attribute, use {#properties}.
    #
    # @example
    #   css = %[
    #     .foo {
    #       background: url(foo.png);
    #       color: #fff;
    #     }
    #
    #     #bar {
    #       font: 42pt 'Comic Sans MS';
    #     }
    #   ]
    #
    #   scss = Sanitize::CSS.new(Sanitize::Config::RELAXED)
    #   scss.stylesheet(css)
    #
    # @return [String] Sanitized CSS stylesheet.
    def stylesheet(css)
      tree = Crass.parse(css, @parse_options)
      tree!(tree)
      Crass::Parser.stringify(tree)
    end

    # Sanitizes the given Crass CSS parse tree and all its children, modifying
    # it in place.
    #
    # @example
    #   css = %[
    #     .foo {
    #       background: url(foo.png);
    #       color: #fff;
    #     }
    #
    #     #bar {
    #       font: 42pt 'Comic Sans MS';
    #     }
    #   ]
    #
    #   scss = Sanitize::CSS.new(Sanitize::Config::RELAXED)
    #   tree = Crass.parse(css)
    #
    #   scss.tree!(tree)
    #
    # The tree must be a list of rules, such as the tree returned by
    # `Crass.parse`. To sanitize a list of declarations, such as the contents
    # of an HTML `style` attribute, use {#properties}.
    #
    # @return [Array] Sanitized Crass CSS parse tree.
    def tree!(tree)
      sanitize_tree!(tree, declarations: false)
      separate_tokens!(tree)
      tree
    end

    # -- Protected Instance Methods --------------------------------------------
    protected

    # Sanitizes a CSS at-rule node. Returns the sanitized node, or `nil` if the
    # current config doesn't allow this at-rule.
    #
    # If _declarations_ is `true`, the at-rule appears in a list of
    # declarations (such as the contents of a style rule) rather than in a list
    # of rules.
    def at_rule!(rule, declarations:)
      name = rule[:name].downcase

      return nil if contains_invalid_node?(rule[:prelude])

      if @at_rules_with_styles.include?(name)
        # Browsers that support CSS nesting parse the block of an at-rule like
        # `@media` that appears in a list of declarations as more declarations
        # rather than as rules, so it must be sanitized as declarations.
        # Otherwise a declaration like `position:fixed;a{}` would be parsed as
        # a style rule with the selector `position:fixed;a` and would bypass
        # the property allowlist.
        styles = if declarations
          Crass::Parser.parse_properties(rule[:block], @parse_options)
        else
          Crass::Parser.parse_rules(rule[:block], @parse_options)
        end

        rule[:block] = sanitize_tree!(styles, declarations: declarations)

      elsif @at_rules_with_properties.include?(name)
        props = Crass::Parser.parse_properties(rule[:block], @parse_options)
        rule[:block] = sanitize_tree!(props, declarations: true)

      elsif @at_rules.include?(name)
        return nil if name == "import" && !import_url_allowed?(rule)
        return nil if rule.has_key?(:block)
      else
        return nil
      end

      rule
    end

    # Returns `true` if the given array of Crass nodes contains an invalid node
    # (see {#invalid_node?}) at any depth.
    def contains_invalid_node?(nodes)
      contains_node?(nodes) { |node| invalid_node?(node) }
    end

    # Returns `true` if the given array of Crass nodes contains a node at any
    # depth for which the given block returns a truthy value.
    def contains_node?(nodes)
      return false unless Array === nodes

      stack = nodes.dup

      until stack.empty?
        node = stack.pop
        next unless Hash === node
        return true if yield(node)

        value = node[:value]
        stack.concat(value) if Array === value
      end

      false
    end

    # Returns `true` if the given CSS function name is an image-related function
    # that may contain image URLs that need to be validated.
    def image_function?(name)
      ["image", "image-set", "-webkit-image-set"].include?(name)
    end

    # Passes the URL value of an @import rule to a block to ensure
    # it's an allowed URL
    def import_url_allowed?(rule)
      return true unless @import_url_validator

      url_token = rule[:tokens].detect { |t| t[:node] == :url || t[:node] == :string }

      # don't allow @imports with no URL value
      return false unless url_token && (import_url = url_token[:value])

      @import_url_validator.call(import_url)
    end

    # Returns `true` if the given Crass node is a `:bad_url` or `:error` node.
    #
    # A bad URL is invalid CSS that a browser will discard, but a parser that
    # disagrees with the browser about where a bad URL ends could be tricked
    # into hiding CSS inside it.
    #
    # An `:error` node is CSS that Crass couldn't or wouldn't parse, such as a
    # block nested more deeply than Crass's maximum nesting depth. Its contents
    # are never inspected, but they're preserved verbatim when the tree is
    # stringified, so a browser would still see them.
    #
    # It's safest to reject any construct that contains either one.
    def invalid_node?(node)
      node[:node] == :bad_url || node[:node] == :error
    end

    # Sanitizes a CSS property node. Returns the sanitized node, or `nil` if the
    # current config doesn't allow this property.
    def property!(prop)
      name = prop[:name].downcase

      # Preserve IE * and _ hacks if desired.
      if @config[:allow_hacks]
        name.slice!(0) if /\A[*_]/.match?(name)
      end

      return nil unless @config[:properties].include?(name)

      nodes = prop[:children].dup
      combined_value = +""

      nodes.each do |child|
        # Reject properties that contain an invalid node at any depth.
        return nil if invalid_node?(child)

        value = child[:value]

        case child[:node]
        when :ident
          combined_value << value.downcase if String === value

        when :function
          if child.key?(:name)
            name = child[:name].downcase

            if url_function?(name)
              return nil unless valid_url?(child)
            end

            if image_function?(name)
              return nil unless valid_image?(child)
            end

            combined_value << name
            return nil if name == "expression" || combined_value == "expression"
          end

          if Array === value
            nodes.concat(value)
          elsif String === value
            lowercase_value = value.downcase
            combined_value << lowercase_value
            return nil if lowercase_value == "expression" || combined_value == "expression"
          end

        when :url
          return nil unless valid_url?(child)

        when :simple_block
          # Reject properties that contain a `{}` block at any depth.
          #
          # A `{}` block isn't valid in a standard property value, and browsers
          # that support CSS nesting will reparse an invalid declaration that
          # contains one as a nested style rule (e.g.
          # `color:hover{position:fixed}` becomes the rule
          # `color:hover { position: fixed }`), which would allow disallowed
          # properties to be smuggled past the sanitizer.
          return nil if child[:start] == "{"

          nodes.concat(value) if Array === value
        end
      end

      prop
    end

    # Sanitizes the given Crass CSS parse tree and all its children, modifying
    # it in place. See {#tree!}.
    #
    # If _declarations_ is `true`, the tree is a list of declarations (such as
    # the contents of a style rule) rather than a list of rules.
    def sanitize_tree!(tree, declarations:)
      preceded_by_property = false

      tree.map! do |node|
        next nil if node.nil?

        case node[:node]
        when :at_rule
          preceded_by_property = false
          next at_rule!(node, declarations: declarations)

        when :comment
          next node if @config[:allow_comments]

        when :property
          prop = property!(node)
          preceded_by_property = !prop.nil?
          next prop

        when :semicolon
          # Only preserve the semicolon if it was preceded by an allowlisted
          # property. Otherwise, omit it in order to prevent redundant
          # semicolons.
          if preceded_by_property
            preceded_by_property = false
            next node
          end

        when :style_rule
          preceded_by_property = false

          # Reject style rules whose selectors contain an invalid node (see
          # {#invalid_node?}) or a semicolon at any depth.
          #
          # A semicolon is never valid in a selector, but if a style rule
          # appears where a browser expects declarations (such as the contents
          # of an `@media` rule in a list of declarations), the browser will
          # treat everything before the semicolon as a declaration. For
          # example, `position:fixed;a{}` would be treated as the declaration
          # `position:fixed` followed by the style rule `a{}`.
          next nil if contains_node?(node.dig(:selector, :tokens)) { |token|
            invalid_node?(token) || token[:node] == :semicolon
          }

          sanitize_tree!(node[:children], declarations: true)
          next node

        when :whitespace
          next node
        end

        nil
      end

      tree
    end

    # Inserts an empty comment between any two adjacent tokens in the given
    # sanitized Crass tree that would otherwise be tokenized differently when
    # the tree is stringified, modifying the tree in place. Returns the kind
    # (see {#token_kinds}) of the last token that would be stringified.
    #
    # Crass discards comments when `:allow_comments` is `false` (and always
    # discards comments in at-rule preludes), so tokens that were separated
    # only by a comment in the original CSS are adjacent in the tree. Without
    # a separator, a browser would tokenize the stringified CSS differently
    # than Crass tokenized the original. For example, `u/**/rl(x)` would
    # become the URL `url(x)` and bypass URL validation, and `//**/*` would
    # become the start of a comment that could hide sanitized CSS and expose
    # CSS that was hidden inside a string.
    #
    # Nodes are visited in the same order in which `Crass::Parser.stringify`
    # stringifies them. _previous_ is the kind of the token that would be
    # stringified immediately before _nodes_.
    def separate_tokens!(nodes, previous = nil)
      return previous unless Array === nodes

      separated = []

      nodes.each do |node|
        if Hash === node
          case node[:node]
          when :at_rule
            separate_tokens!(node[:prelude], :at_keyword)
            separate_tokens!(node[:block]) if node[:block]
            previous = nil

          when :comment
            previous = nil

          when :simple_block
            if FUSING_TOKEN_KINDS[previous]&.include?(node[:start])
              separated << {node: :comment, raw: "/**/", value: ""}
            end

            separate_tokens!(node[:value])
            previous = nil

          when :style_rule
            separate_tokens!(node.dig(:selector, :tokens), previous)
            separate_tokens!(node[:children])
            previous = nil

          else
            if node.key?(:raw)
              first, last = token_kinds(node)

              if FUSING_TOKEN_KINDS[previous]&.include?(first)
                separated << {node: :comment, raw: "/**/", value: ""}
              end

              previous = last
            else
              previous = separate_tokens!(node[:tokens], previous)
            end
          end
        end

        separated << node
      end

      nodes.replace(separated) if separated.size != nodes.size
      previous
    end

    # Returns `true` if the given CSS function name is a substitution function
    # whose value is determined by the browser at computed-value time. This
    # includes calls to custom functions defined with `@function`, whose names
    # begin with `--`.
    def substitution_function?(name)
      name.start_with?("--") || ["attr", "env", "if", "inherit", "var"].include?(name)
    end

    # Returns the kinds (see {FUSING_TOKEN_KINDS}) of the given Crass token as
    # a two-element array. The first element is the kind that determines
    # whether the token fuses with a preceding token, and the second is the
    # kind that determines whether it fuses with a following token. Either may
    # be `nil` if the token can't fuse in that direction.
    def token_kinds(token)
      type = token[:node]

      kinds = case type
      when :at_keyword, :hash
        [nil, type]

      when :bad_url, :cdc, :function, :url
        [type, nil]

      when :dimension, :ident, :number
        [type, type]

      when :percentage
        [type, nil]

      when :delim
        [token[:value], token[:value]]

      when :unicode_range
        # Browsers tokenize a unicode range like `U+0-7F` as an ident followed
        # by numbers and dimensions.
        [:ident, :dimension]

      when :column, :dash_match, :include_match, :prefix_match, :substring_match, :suffix_match
        # Browsers tokenize these as a pair of delims, like `|` and `=`. The
        # first delim matters because `/` followed by `*=` would start a
        # comment.
        raw = token[:raw].to_s
        [raw[0], raw[-1]]

      when :"("
        ["(", nil]

      when :whitespace
        [:whitespace, nil]

      else
        [nil, nil]
      end

      # When :allow_hacks is enabled, Crass tokenizes the IE `*` hack (like
      # `*color`) as a single token whose raw text includes the `*`, but
      # browsers tokenize the `*` as a separate delim, which would start a
      # comment if it followed a `/`.
      kinds[0] = "*" if type != :delim && token[:raw]&.start_with?("*")

      kinds[1] = :hex_escape if kinds[1] && TRAILING_HEX_ESCAPE.match?(token[:raw].to_s)

      kinds
    end

    # Returns `true` if the given CSS function name is a URL function like
    # `url()` or `src()`.
    def url_function?(name)
      ["src", "url"].include?(name)
    end

    # Returns `true` if the given URL string uses an allowlisted protocol, or is
    # relative and relative URLs are allowlisted.
    def url_protocol_allowed?(url)
      if url =~ Sanitize::REGEX_PROTOCOL
        @config[:protocols].include?($1.downcase)
      else
        @config[:protocols].include?(:relative)
      end
    end

    # Returns `true` if the given node (which may be of type `:url` or
    # `:function`, since the CSS syntax can produce both) uses an allowlisted
    # protocol. A `:function` node may be either a `url()` or `src()` function.
    def valid_url?(node)
      type = node[:node]

      if type == :function
        return false unless node.key?(:name) && url_function?(node[:name].downcase)
        return false unless Array === node[:value]

        # A URL function's `:value` should be an array containing no more than
        # one `:string` node and any number of `:whitespace` nodes.
        #
        # If it contains more than one `:string` node, or if it contains any
        # other nodes except `:whitespace` nodes, it's not valid.
        url_string_node = nil

        node[:value].each do |token|
          return false unless Hash === token

          case token[:node]
          when :string
            return false unless url_string_node.nil?
            url_string_node = token

          when :whitespace
            next

          else
            return false
          end
        end

        return false if url_string_node.nil?
        url = url_string_node[:value]
      elsif type == :url
        url = node[:value]
      else
        return false
      end

      url_protocol_allowed?(url)
    end

    # Returns `true` if the given node is an image-related function in which
    # every string at any depth (other than a MIME type in a `type()` function)
    # uses an allowlisted protocol, and which contains no substitution functions
    # (see {#substitution_function?}) at any depth.
    #
    # Substitution functions are rejected because their values aren't known
    # until a browser computes them and could be URLs that use a disallowed
    # protocol. For example, `image-set(var(--x) 1x)` would load an image from
    # `http://example.com` if `--x` were set to `"http://example.com"`.
    def valid_image?(node)
      return false unless node[:node] == :function
      return false unless node.key?(:name) && image_function?(node[:name].downcase)
      return false unless Array === node[:value]

      stack = node[:value].map { |token| [token, nil] }

      until stack.empty?
        token, parent_function_name = stack.pop
        return false unless Hash === token

        function_name = nil

        case token[:node]
        when :function
          function_name = token[:name].to_s.downcase
          return false if substitution_function?(function_name)

        when :string
          unless parent_function_name == "type"
            return false unless url_protocol_allowed?(token[:value])
          end
        end

        value = token[:value]
        stack.concat(value.map { |child| [child, function_name] }) if Array === value
      end

      true
    end
  end
end
