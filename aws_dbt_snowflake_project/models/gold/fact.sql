{% set metadata_fact=[
    {
        "table": 'airbnb.gold.obt',
        "columns": 'obt.booking_id,obt.listing_id,obt.host_id,obt.total_booking_amount,obt.accommodates,obt.bedrooms,obt.bathrooms,obt.price_per_night,obt.response_rate',
        "alias": 'obt'
    },
    {   
        "table":'airbnb.gold.dim_bookings',
        "alias": 'bookings_dim',
        "join": 'obt.booking_id = bookings_dim.booking_id'
    },
    {
        "table": "airbnb.gold.dim_listings",    
        "alias": "listings_dim",
        "join": "obt.listing_id = listings_dim.listing_id"
    },
    {
        "table": 'airbnb.gold.dim_hosts',
        "alias": 'hosts_dim',
        "join": "obt.host_id = hosts_dim.host_id"
    }
]%}

select 
    {{ metadata_fact[0]["columns"] }}
from
    {% for config in metadata_fact %}
        {% if loop.first %}
            {{config["table"]}} as {{ config["alias"]}}
        {% else %}
            left join   
                {{ config["table"]}} as {{ config["alias"]}}
            on {{ config["join"]}}
        {% endif %}
    {% endfor %}
