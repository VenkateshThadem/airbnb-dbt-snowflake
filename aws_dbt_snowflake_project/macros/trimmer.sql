{% macro trimmer(cols) %}
  {{cols | trim | upper}}
{% endmacro %}