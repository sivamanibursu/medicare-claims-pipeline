-- Put each model in the schema it names (e.g. GOLD), instead of dbt's default SILVER_GOLD.
-- Models that name no schema stay in the profile's schema, SILVER.
{% macro generate_schema_name(custom_schema_name, node) -%}
    {%- if custom_schema_name is none -%}
        {{ target.schema }}
    {%- else -%}
        {{ custom_schema_name | trim }}
    {%- endif -%}
{%- endmacro %}
