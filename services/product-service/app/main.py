from contextlib import asynccontextmanager

from fastapi import Depends, FastAPI, HTTPException, status
from prometheus_fastapi_instrumentator import Instrumentator
from sqlalchemy.orm import Session

from .database import Base, SessionLocal, engine, get_db
from .models import Product
from .schemas import ProductCreate, ProductResponse, StockUpdate


SAMPLE_PRODUCTS = [
    {"name": "Laptop", "description": "Student laptop", "price": 899.99, "stock": 20},
    {"name": "Smartphone", "description": "Unlocked smartphone", "price": 499.99, "stock": 25},
    {"name": "Headphones", "description": "Wireless headphones", "price": 79.99, "stock": 40},
    {"name": "Keyboard", "description": "Mechanical keyboard", "price": 89.99, "stock": 35},
    {"name": "Mouse", "description": "Wireless mouse", "price": 29.99, "stock": 50},
    {"name": "Monitor", "description": "24-inch monitor", "price": 199.99, "stock": 15},
    {"name": "Webcam", "description": "1080p webcam", "price": 49.99, "stock": 30},
    {"name": "Speaker", "description": "Bluetooth speaker", "price": 59.99, "stock": 22},
    {"name": "Tablet", "description": "10-inch tablet", "price": 299.99, "stock": 18},
    {"name": "Smartwatch", "description": "Fitness smartwatch", "price": 149.99, "stock": 27},
]


def seed_products(db: Session):
    # Seeding only when empty preserves products added during normal operation.
    if db.query(Product).first() is None:
        db.add_all([Product(**product) for product in SAMPLE_PRODUCTS])
        db.commit()


@asynccontextmanager
async def lifespan(app: FastAPI):
    Base.metadata.create_all(bind=engine)
    db = SessionLocal()
    try:
        seed_products(db)
    finally:
        db.close()
    yield


app = FastAPI(title="Product Service", lifespan=lifespan)
Instrumentator().instrument(app).expose(app)


@app.get("/products", response_model=list[ProductResponse])
def list_products(db: Session = Depends(get_db)):
    return db.query(Product).order_by(Product.id).all()


@app.get("/products/{product_id}", response_model=ProductResponse)
def get_product(product_id: int, db: Session = Depends(get_db)):
    product = db.query(Product).filter(Product.id == product_id).first()
    if product is None:
        raise HTTPException(status_code=404, detail="Product not found")
    return product


@app.post(
    "/products",
    response_model=ProductResponse,
    status_code=status.HTTP_201_CREATED,
)
def create_product(payload: ProductCreate, db: Session = Depends(get_db)):
    product = Product(**payload.model_dump())
    db.add(product)
    db.commit()
    db.refresh(product)
    return product


@app.patch("/products/{product_id}/stock", response_model=ProductResponse)
def reduce_stock(
    product_id: int,
    payload: StockUpdate,
    db: Session = Depends(get_db),
):
    product = db.query(Product).filter(Product.id == product_id).first()
    if product is None:
        raise HTTPException(status_code=404, detail="Product not found")
    if product.stock < payload.quantity:
        raise HTTPException(status_code=400, detail="Insufficient stock")

    product.stock -= payload.quantity
    db.commit()
    db.refresh(product)
    return product


@app.get("/health")
def health():
    return {"status": "ok"}
