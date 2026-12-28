{{
    config(
        severity = 'warn'
    )
}}

select 
    1 as flag
from
    {{ source('staging','bookings')}}
where booking_amount < 200