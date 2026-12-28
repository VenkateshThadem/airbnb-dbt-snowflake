{% macro tag(cols) %}
    case 
        when {{cols}} < 100 then 'low'
        when {{cols}} < 200 then 'medium'
        else 'high'
    end
{% endmacro %}