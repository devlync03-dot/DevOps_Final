from pydantic import BaseModel, Field


class OrderItemInput(BaseModel):
    product_id: int = Field(gt=0)
    quantity: int = Field(gt=0)


class CreateOrderRequest(BaseModel):
    items: list[OrderItemInput] = Field(min_length=1)


class OrderItemResponse(BaseModel):
    product_id: int
    quantity: int
    price: float

    model_config = {"from_attributes": True}


class OrderResponse(BaseModel):
    id: int
    user_id: int
    total: float
    status: str
    items: list[OrderItemResponse]

    model_config = {"from_attributes": True}
