# frozen_string_literal: true

class Sanitize
  module Transformers
    module CSS
      # Enforces a CSS allowlist on the contents of `style` attributes.
      class CleanAttribute
        def initialize(sanitizer_or_config)
          @scss = if Sanitize::CSS === sanitizer_or_config
            sanitizer_or_config
          else
            Sanitize::CSS.new(sanitizer_or_config)
          end
        end

        def call(env)
          node = env[:node]

          return unless node.type == Nokogiri::XML::Node::ELEMENT_NODE &&
            node.key?("style") && !env[:is_allowlisted]

          attr = node.attribute("style")
          css = @scss.properties(attr.value)

          if css.strip.empty?
            attr.unlink
          else
            attr.value = css
          end
        end
      end

      # Enforces a CSS allowlist on the contents of `<style>` elements.
      class CleanElement
        def initialize(sanitizer_or_config)
          @scss = if Sanitize::CSS === sanitizer_or_config
            sanitizer_or_config
          else
            Sanitize::CSS.new(sanitizer_or_config)
          end
        end

        def call(env)
          node = env[:node]

          return unless node.type == Nokogiri::XML::Node::ELEMENT_NODE &&
            env[:node_name] == "style"

          # Nokogiri only serializes the text of a `<style>` element without
          # escaping it if the element is in the HTML namespace and its name is
          # lowercase, but browsers parse `<STYLE>` or a `<style>` element in
          # any namespace other than MathML or SVG as an HTML `<style>` element
          # and wouldn't unescape the CSS. An element like this can only be
          # created programmatically.
          unless Transformers::CleanElement::FOREIGN_NAMESPACE_ROOTS.key?(node.namespace&.href)
            node.namespace = nil unless node.namespace.nil?
            node.name = "style" unless node.name == "style"
          end

          css = @scss.stylesheet(node.content)

          # The original contents are removed even if the element is removed so
          # that they won't be traversed, since they'll never be part of the
          # output.
          node.children.unlink

          if css.strip.empty?
            node.unlink
          else
            # Escape anything that would end the `<style>` element early. Only
            # `</style` is escaped since escaping the `/` in other contexts
            # could change how the CSS is parsed, such as by preventing `/*`
            # from starting a comment in `</*`.
            css.gsub!(%r{</(?=style)}i, '<\/')
            node << Nokogiri::XML::Text.new(css, node.document)
          end
        end
      end
    end
  end
end
