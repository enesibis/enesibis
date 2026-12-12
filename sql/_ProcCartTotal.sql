SET ANSI_NULLS ON
GO
SET QUOTED_IDENTIFIER ON
GO



/* ==================================================================================================
   GÜVENLİK İNCELEMESİ - _ProcCartTotal  (_ProcCart TranType 24'ün ayrı kopyası)
   Düzeltilen SQL injection noktaları (normal değerlerde üretilen SQL ve dönen kolonlar aynı):
     @DBName       : ParamSql ve sepet sorgusundaki USE içinde HAM ekleniyordu -> QUOTENAME (@DBNameQ).
                     İç içe _FrontProcCart çağrısında metin olarak giden DB adı tırnak kaçışlı (@DBNameS).
     @LanguageCode : 11 yerde tırnak kaçışı olmadan '...' içine ekleniyordu -> @LanguageCodeS.
     @PriceBy      : kolon adı olarak ekleniyor (Currency.<PriceBy>) -> sadece harf/rakam/alt çizgi.
     @CartID       : tek sayı olmalı (orijinalde de int dönüşüm hatası veriyordu, artık açıkça kontrol ediliyor).
     @UseCurrencyType, @CurrencyPriceType : iç içe çağrıda tırnak kaçışı eklendi.
   NOT (yetkilendirme): @CustomerID, @CompanyID, @UserAccountID uygulamadan geliyor; uygulama bunları oturumdan
        almalı, aksi halde başka müşterinin sepeti görülebilir/SpecialDiscount4 güncellenebilir (IDOR).
   NOT: @DepotID NULL ise iç içe _FrontProcCart çağrı metni NULL olur, tüm sorgu NULL'a döner: HİÇBİR ŞEY DÖNMEZ.
        Davranış korunmak için değiştirilmedi.
   NOT: @CurrencyID NVARCHAR(2), @PriceDecimal NVARCHAR(1), @TaxInRatio NVARCHAR(2) ile metne çevriliyor:
        büyük değerlerde "Arithmetic overflow" hatası alınır.
   NOT: Firmaya özel davranışlar DB adıyla koda gömülü (b2bdurlas, b2bdurmuslar, demo3, b2bY3k, b2bHRS, b2bpanoto,
        b2beurobump, b2bsaygili, b2barfel, b2bmaspar, B2BArtlastik).
   GEREKSİZ: @BonusTable parametresi kullanılmıyor. Çok sayıda hata ayıklama satırı ve eski kod yorum içinde duruyor.
   ================================================================================================== */
ALTER PROC [dbo].[_ProcCartTotal]
@DBName							SYSNAME,
@Trantype						INT=NULL,
@CartID							nvarchar(1000)=NULL,
@CustomerID						UNIQUEIDENTIFIER=NULL,
@LanguageCode					VARCHAR(3)=NULL,
@CustomerGroupID				INT=NULL,
@PriceBy						NVARCHAR(20)='saleprice',
@CurrencyID						INT=1,
@BonusTable  BonusTableType		READONLY,
@CartTime						INT=0,
@UsePromotion					bit=0,
@PriceDecimal 					int=2,
@Islogin						int=1,
@CompanyID						int=null ,
@TaxInRatio						int=1,
@DepotID       					int=NULL,
@UserAccountID					UNIQUEIDENTIFIER='00000000-0000-0000-0000-000000000000',
@CustomerDiscount		decimal(18,2)=0,
@CustomerExtraDiscount	decimal(18,2)=0,	
@CustomerIncreaseRate	decimal(18,2)=1,	
@CustomerGroupDiscount	decimal(18,2)=0,	
@NoTax					bit=0,
@DiscountOption			Int=0,
@ProductSQLType int=1,
@CustomerDiscount1 DECIMAL(18, 2) = 0,
@CustomerDiscount2 DECIMAL(18, 2) = 0,
@CustomerDiscount3 DECIMAL(18, 2) = 0,
@ApplyDiscount bit=null,
@UseCurrencyType nvarchar(5)='true',
@CurrencyPriceType nvarchar(5)='1',
@CartTotal DECIMAL(18, 2)=null OUTPUT,
@PaymentMethodID int=1
AS


	DECLARE @DiscountOptionString NVARCHAR(max)

	/* [SQLi] Güvenli DB adı (QUOTENAME), metin içine girecek DB adı ve dil kodu için tırnak kaçışı */
	DECLARE @DBNameBare NVARCHAR(256) = LTRIM(RTRIM(@DBName))
	IF @DBNameBare LIKE N'[[]%]' SET @DBNameBare = REPLACE(SUBSTRING(@DBNameBare,2,LEN(@DBNameBare)-2),N']]',N']')
	DECLARE @DBNameQ NVARCHAR(300) = QUOTENAME(@DBNameBare)
	DECLARE @DBNameS NVARCHAR(600) = REPLACE(@DBName, N'''', N'''''')
	DECLARE @LanguageCodeS VARCHAR(10) = REPLACE(@LanguageCode, '''', '''''')

	/* [SQLi] @CartID tek sayı olarak kullanılıyor (orijinalde de int dönüşüm hatası veriyordu); açıkça kontrol ediliyor. */
	IF @Trantype = 24 AND @CartID IS NOT NULL AND TRY_CONVERT(INT, @CartID) IS NULL
	BEGIN
		RAISERROR(N'Invalid parameter: CartID', 16, 1);
		RETURN;
	END
	/* [SQLi] @PriceBy kolon adı olarak ekleniyor (Currency.<PriceBy>): sadece harf/rakam/alt çizgi. */
	IF @Trantype = 24 AND @PriceBy COLLATE Latin1_General_BIN LIKE N'%[^A-Za-z0-9_]%'
	BEGIN
		RAISERROR(N'Invalid parameter: PriceBy', 16, 1);
		RETURN;
	END

/* TranType 24 (tek TranType): Sepet detay listesi + toplamlar.
   1) ParamSql: bayi ayarları, firma/müşteri parametreleri, varsayılan para birimi ve müşteri grubu okunur.
   2) Firma sepet limiti parametresi açıksa _FrontProcCart ile sepet toplamı hesaplanır ve limit iskontosu
      (SpecialDiscount4) CartDetail'de güncellenir (b2bHRS/b2bpanoto için toplam 10000 ve üstündeyse sabit iskonto).
   3) Sepet satırları #PROVACART'a alınır; her satır için fiyat, indirimler (Discount1..14), KDV, ara toplam,
      stok, depo, varyasyon ve resim bilgileri döner.
   4) Kategoriye göre gruplama parametresi açıksa (ParameterOrder 2^13) kategori bazlı toplamlar ikinci sonuç
      kümesi olarak döner.
   Diğer TranType değerlerinde prosedür hiçbir şey yapmaz. */
if  @Trantype=24 
	Begin


		Declare @ParamSql as nvarchar(max)
		set @ParamSql= 	'USE ' + @DBNameQ + ';
		select @ParameterOrder=ParameterOrder,@ParameterAdmin=ParameterAdmin,@MaximumOrderQuantity=MaximumOrderQuantity from DealerSettings
		select @ParameterSoftware=company.ParameterSoftware,@CustomerDiscountID=Company.CustomerDiscountID from company
		where Company.CompanyID = ''' + CAST(@CompanyID AS NVARCHAR(50)) + '''

		select @CartAdmin=isnull(CartAdmin,0),@ParameterCustomer=ParameterCustomer from Customer where CustomerID=''' + CAST(@CustomerID AS NVARCHAR(50)) + '''

		select top 1 @PaymentType=PaymentType from cartdetail where customerID=''' + CAST(@CustomerID AS NVARCHAR(50)) + '''



		select @DefaultCurrencyID=CurrencyID from currency where DefaultCurrency=1

		'
		if @CustomerGroupID is null
		set @ParamSql+='select @CustomerGroupIDParam=CustomerGroupID from CustomerGroup where isDefault=1'

		DECLARE @retval1 int,@ParameterOrder int,@ParameterSoftware int,@ParameterAdmin bigint, @retval2 int,@CustomerDiscountID int, @retval3 int,@CartAdmin int, @retval4 int,@retval5 bigint, @ParameterCustomer int, @retval6 int,@MaximumOrderQuantity int, @retval7 int,@PaymentType int,@retval8 int,@ParameterProduct int, @retval9 int,@DefaultCurrencyID int,@retval11 int,@CustomerGroupIDParam int,@retval12 int
		EXEC sp_executesql @ParamSql, 
		N'@ParameterOrder int OUTPUT,
		@ParameterSoftware int OUTPUT,
		@CustomerDiscountID int OUTPUT,
		@CartAdmin int OUTPUT,
		@ParameterAdmin bigint OUTPUT,
		@ParameterCustomer int OUTPUT,
		@MaximumOrderQuantity int OUTPUT,
		@PaymentType int OUTPUT,
		@ParameterProduct int OUTPUT,
		@DefaultCurrencyID int OUTPUT,
		@CustomerGroupIDParam int OUTPUT
		',
		@ParameterOrder=@Retval1 OUTPUT,
		@ParameterSoftware=@Retval2 OUTPUT,
		@CustomerDiscountID=@Retval3 OUTPUT,
		@CartAdmin=@retval4 OUTPUT,
		@ParameterAdmin=@retval5 OUTPUT,
		@ParameterCustomer=@retval6 OUTPUT,
		@MaximumOrderQuantity=@retval7 OUTPUT,
		@PaymentType=@retval8 OUTPUT,
		@ParameterProduct=@retval9 OUTPUT,
		@DefaultCurrencyID=@retval11 OUTPUT,
		@CustomerGroupIDParam=@retval12 OUTPUT;
		
		set @ParameterOrder=ISNULL(@Retval1,0)
		set @ParameterSoftware=ISNULL(@Retval2,0)
		set @CustomerDiscountID=ISNULL(@Retval3,0)
		set @CartAdmin=ISNULL(@retval4,0)
		set @ParameterAdmin=ISNULL(@retval5,0)
		set @ParameterCustomer=ISNULL(@retval6,0)
		set @MaximumOrderQuantity=ISNULL(@retval7,0)		
		set @PaymentType=ISNULL(@retval8,0)
		set @ParameterProduct=ISNULL(@retval9,0)
		set @DefaultCurrencyID=ISNULL(@retval11,0)
		
		if @CustomerGroupID is null
		set @CustomerGroupID=ISNULL(@retval12,1)
				/*Statik Duruma Göre Geçilen Degerler Bitişi*/
	End
DECLARE @SQLURUN NVARCHAR(MAX)



IF @Trantype=24 
BEGIN
/*boş ise cari ödeme tipi set edildi.*/
if @PaymentMethodID is null
set @PaymentMethodID=3
/* select @ParamSql,@ParameterOrder */
			/* MASPAR Temsilci girişi yapıldığında CustomerID gelmeyecek. @CartAdmin=1 yaparak CompanyID ye göre sepeti gösterme yapılıyor. */
			if @CustomerID is null
				/* Tüm Sepetleri Görür */
				set @ParameterCustomer=POWER(2,8)

	set @DiscountOptionString = ' ((ISNULL(Price.PriceValue,0)>0 and GETDATE()>= ISNULL(Price.PriceStartDate, ''01.01.2000'') AND GETDATE()<ISNULL(Price.PriceEndDate+1, ''01.01.2033'')) or (ISNULL(Price.PriceRatio,0)>0 and GETDATE()>= ISNULL(Price.PriceStartDate, ''01.01.2000'') AND GETDATE()<ISNULL(Price.PriceEndDate+1, ''01.01.2033'')) or  isnull(Price.CompanyID,0)>0)  and '+cast(@ParameterSoftware as nvarchar(10))+'<>4'
			
			/* set @DiscountOptionString = ' (isnull(Price.PriceValue,0)>0 or isnull(Price.PriceRatio,0)>0 or  isnull(Price.CompanyID,0)>0) and '+cast(@ParameterSoftware as nvarchar(10))+'<>4' */

				/* set @DiscountOptionString = ' (ISNULL(Price.PriceValue, 0) > 0 and GETDATE()>= ISNULL(Price.PriceStartDate, ''01.01.2000'') AND GETDATE()<ISNULL(Price.PriceEndDate+1, ''01.01.2033'')) OR (ISNULL(Price.PriceRatio,0)>0 and GETDATE()>' */
				/* set @DiscountOptionString += '= ISNULL(Price.PriceStartDate, ''01.01.2000'') AND GETDATE()<ISNULL(Price.PriceEndDate+1, ''01.01.2033'')) OR ISNULL(Price.CompanyID, 0) > 0  and '+cast(@ParameterSoftware as nvarchar(10))+'<>4' */


			if  @DBName='b2bdurlas' or @DBName='b2bdurmuslar'  or @DBName='demo3' 
			set @DiscountOptionString+= ' and (isnull(CompanyBrandProduct.ParameterID,0)&1<>1 and isnull(@ParameterCompany,0)&1<>1) ' /* False yaprak ürün bazındaki kampyalar pasif oluyor */
		

				/* Ürün kartında Sabit fiyat, indirim oranı ve diğer indirimler aktif olsun*/
			if CAST(@DiscountOption AS NVARCHAR)=1
			Begin
				set @DiscountOptionString='1<>1' 
			End
			else if CAST(@DiscountOption AS NVARCHAR)=3
			BEGIN
				if @DBName='b2bY3k'/* Y3k Price Ratio indirimlerinde diğer iskontolarda çalışsın istiyor.*/
				set @DiscountOptionString = ' isnull(Price.PriceValue,0)>0 and isnull(Price.PriceRatio,0)=0  '
			END
			else if CAST(@DiscountOption AS NVARCHAR)=4 /* Aksay pricevalue ve  Price Ratio aynı anda girilince Privavalue, sadece priceRatio girilince PriceRatio çalışsın..*/
			Begin
				set @DiscountOptionString = ' ISNULL(Price.PriceValue, 0) > 0  '
			End


			SELECT @SQLURUN =''; 
		
			SELECT @SQLURUN +='
			USE ' + @DBNameQ + '; 
			'

		
				SELECT @SQLURUN +='
			IF OBJECT_ID(''tempdb..#PROVACART'') IS NOT NULL DROP TABLE #PROVACART

	
			DECLARE @CustomerDiscount float=0
			DECLARE @CustomerExtraDiscount float=0
			DECLARE @ParameterCompany int=0
			DECLARE @NoTax bit=0
			DECLARE @TaxFree bit=0
			DECLARE @CustomerGroupDiscount float=0
			DECLARE @CustomerGroupID int=0
			DECLARE @CurrencyID int = '+CAST(@CurrencyID AS NVARCHAR(2))+'
			DECLARE @TaxInRatio int=' + CAST(@TaxInRatio AS NVARCHAR(2)) + '
			DECLARE @CustomerIncreaseRate float=1
			DECLARE @Saleprice float
			DECLARE @CurrencyTokenChanged NVARCHAR(3)
			DECLARE @CurrencyCodeChanged NVARCHAR(3)
			DECLARE @CustomerDiscount3 decimal(18,'+CAST(@PriceDecimal AS NVARCHAR(1))+')
			DECLARE @CartLimit decimal(18,'+CAST(@PriceDecimal AS NVARCHAR(1))+')
			IF @CurrencyID =-1 or @CurrencyID =0 
			SELECT TOP 1 @CurrencyID=CartCurrencyID from [language] where code='''+@LanguageCodeS+'''
			set @NoTax='+cast(@NoTax as nvarchar)+'
			
			SELECT @Saleprice=saleprice,@CurrencyTokenChanged=CurrencyToken, @CurrencyCodeChanged=CurrencyCode from Currency  where CurrencyID=@CurrencyID
			'

			

			/* MASPAR Müşteri temsilcisi girişi olduğunda CustomerID null gelecek. CompanyID ye göre veri dönme */
			IF @Islogin=1
				if @CompanyID <>0 and not @CustomerID is null
				set @SQLURUN += 	' 	SELECT @CustomerIncreaseRate=	(1+Cast(isnull(Customer.IncreaseRate,0)/100 as decimal(18,2)))* (1+Cast(isnull(Customer.ExtraIncreaseRate,0)/100 as decimal(18,2))),@CustomerGroupID=CustomerGroup.CustomerGroupID,  @CustomerDiscount=iif(Customer.CustomerRole=1,0,isnull(Company.Discount,0))  ,@CustomerExtraDiscount=isnull(Customer.ExtraDiscount,0) ,@CustomerGroupDiscount=isnull(CustomerGroup.IncreaseRate,0),@ParameterCompany=ISNULL(ParameterCompany,0),@CustomerDiscount3=Company.CustomerDiscount3,@CartLimit=CartLimit from Company with (nolock) INNER JOIN CustomerGroup with (nolock) ON Company.CustomerGroupID = CustomerGroup.CustomerGroupID INNER JOIN customer with (nolock) ON Company.CompanyID = customer.CompanyID 
				 where Company.CompanyID = ''' + CAST(@CompanyID AS NVARCHAR(50)) + ''' and Customer.CustomerID='''+CAST(@CustomerID AS NVARCHAR(50))+''''

				else if not @CustomerID is null
				SELECT @SQLURUN +='
				SELECT @CustomerIncreaseRate=	(1+Cast(isnull(Customer.IncreaseRate,0)/100 as decimal(18,2)))* (1+Cast(isnull(Customer.ExtraIncreaseRate,0)/100 as decimal(18,2))),@CustomerGroupID=CustomerGroup.CustomerGroupID, @CustomerDiscount=isnull(Customer.Discount,0) ,@CustomerExtraDiscount=isnull(Customer.ExtraDiscount,0) ,@CustomerGroupDiscount=isnull(CustomerGroup.IncreaseRate,0) from Customer with (nolock) INNER JOIN CustomerGroup with (nolock) ON Customer.CustomerGroupID = CustomerGroup.CustomerGroupID 
				 where Customer.CustomerID='''+CAST(@CustomerID AS NVARCHAR(50))+''''
				else
				/* MASPAR CustomerID gelmiyorsa, yani temsilci ile giriş yaptıysa CompanyID ye göre bilgiler alınıyor. */
				SELECT @SQLURUN +=' 
				SELECT @CustomerIncreaseRate=	0,@CustomerGroupID=CustomerGroup.CustomerGroupID,  @CustomerDiscount=iif(Customer.CustomerRole=1,0,isnull(Company.Discount,0))  ,@CustomerExtraDiscount=isnull(Company.ExtraDiscount,0) ,@CustomerGroupDiscount=isnull(CustomerGroup.IncreaseRate,0),@CustomerDiscount3=Company.CustomerDiscount3,@CartLimit=CartLimit from Company with (nolock) INNER JOIN CustomerGroup with (nolock) ON Company.CustomerGroupID = CustomerGroup.CustomerGroupID 
				 where Company.CompanyID='''+CAST(@CompanyID AS NVARCHAR(50))+''' '
			ELSE
			SELECT @SQLURUN +='
			SELECT @CustomerGroupID=CustomerGroup.CustomerGroupID, @CustomerDiscount=0 ,@CustomerExtraDiscount=0 ,@CustomerGroupDiscount=isnull(CustomerGroup.IncreaseRate,0) from CustomerGroup with (nolock) where CustomerGroup.isdefault=1'
			SELECT @SQLURUN +='

			 IF @NoTax=0
			 BEGIN
				IF @TaxInRatio=0
				BEGIN
					SET @NoTax=1
				END
			 END
			 ELSE
			 SET @TaxFree=1
			'

			
			DECLARE @ShopproMain nvarchar(100)
		set @ShopproMain=(SELECT db_name())

			DECLARE @CartDiscount  nvarchar(10)

		if @DBName='b2bHRS' or @DBName='b2bpanoto'
		BEGIN
			if @DBName='b2bHRS'
			set @CartDiscount='6.25'
			else if @DBName='b2bpanoto'
			set @CartDiscount='1'

			SELECT @SQLURUN +='			
		 /*Sipariş total fiyatı güncelliyor */
		 	declare @CartTotal1 decimal(18,2)
			if  @ParameterCompany&power(2,9)=power(2,9)
			BEGIN
			EXEC '+@ShopproMain+'.dbo.[_FrontProcCart] @DBNAME = '''+@DBNameS+''',@CustomerID = '''+CAST(@CustomerID AS NVARCHAR(50))+''', @ApplyDiscount =1, @LanguageCode='''+CAST(@LanguageCodeS AS NVARCHAR(50))+''',@Trantype=14, @CartTotal1 = @CartTotal1 OUTPUT;
			
			if @CartTotal1>=10000
				UPDATE Cartdetail SET SpecialDiscount4='+CAST(@CartDiscount AS NVARCHAR(10)) +' WHERE  CustomerID='''+CAST(@CustomerID AS NVARCHAR(50))+'''
				else
				UPDATE Cartdetail SET SpecialDiscount4=NULL  WHERE  CustomerID='''+CAST(@CustomerID AS NVARCHAR(50))+'''
 
			END
			Else
				UPDATE Cartdetail SET SpecialDiscount4=NULL  WHERE  CustomerID='''+CAST(@CustomerID AS NVARCHAR(50))+'''
			'
			END
		/* if @DBName<>'b2clensevi' */
SELECT @SQLURUN +='
						declare @CartTotal decimal(18,2)
						if  @ParameterCompany&power(2,9)=power(2,9)
						/*Sepet limit parametresi*/
						/*Eğer sepet toplam tutar sepet limitinden fazla ise iskonto yapıyor. Ödeme tipine göre indirim oluyor*/
						BEGIN
						exec '+@ShopproMain+'.dbo._FrontProcCart @DBName='''+@DBNameS+''',@Trantype=14,@ApplyDiscount =1,@CustomerID='''+CAST(@CustomerID AS NVARCHAR(50))+''',@LanguageCode='''+CAST(@LanguageCodeS AS NVARCHAR(50))+''',@CustomerGroupID='+cast(@CustomerGroupID as nvarchar)+',@PriceBy='''+cast(@PriceBy as nvarchar(50))+''',@CurrencyID='+cast(@CurrencyID as nvarchar)+',@CartTime='''+cast(ISNULL(@CartTime,1) as nvarchar(2))+''',@UsePromotion='+cast(isnull(@UsePromotion,0) as nvarchar)+',@DiscountOption='''+cast(@DiscountOption as nvarchar(10))+''',@PriceDecimal='''+cast(@PriceDecimal as nvarchar(3))+''',@CompanyID='+cast(isnull(@CompanyID,0) as nvarchar)+',@TaxInRatio='''+cast(@TaxInRatio as nvarchar(2))+''',@Islogin='+cast(@Islogin as nvarchar)+',@CustomerDiscount='+cast(isnull(@CustomerDiscount,0) as nvarchar)+',@CustomerExtraDiscount='+cast(isnull(@CustomerExtraDiscount,0) as nvarchar)+',@CustomerIncreaseRate='+cast(isnull(@CustomerIncreaseRate,0) as nvarchar)+',@CustomerGroupDiscount='+cast(isnull(@CustomerGroupDiscount,0) as nvarchar)+',@NoTax='+cast(@NoTax as nvarchar)+',@CustomerDiscount1='+cast(isnull(@CustomerDiscount1,0) as nvarchar)+',@CustomerDiscount2='+cast(isnull(@CustomerDiscount2,0) as nvarchar)+',@CustomerDiscount3='+cast(isnull(@CustomerDiscount3,0) as nvarchar)+',@ProductSQLType='''+cast(isnull(@ProductSQLType,'4') as nvarchar(2))+''',@DepotID='''+cast(@DepotID as nvarchar(10))+''',@UseCurrencyType='''+REPLACE(cast(isnull(@UseCurrencyType,'1') as nvarchar(10)),'''','''''')+''',@CurrencyPriceType='''+REPLACE(cast(isnull(@CurrencyPriceType,'1') as nvarchar(20)),'''','''''')+''',@PaymentMethodID='''+cast(@PaymentMethodID as nvarchar(10))+''',@CartTotal = @CartTotal OUTPUT;
			
						if @CartTotal>=@CartLimit
							UPDATE Cartdetail SET SpecialDiscount4=@CustomerDiscount3 WHERE  CustomerID='''+CAST(@CustomerID AS NVARCHAR(50))+'''
							else
							UPDATE Cartdetail SET SpecialDiscount4=NULL  WHERE  CustomerID='''+CAST(@CustomerID AS NVARCHAR(50))+'''
 
						END
						Else
							UPDATE Cartdetail SET SpecialDiscount4=NULL  WHERE  CustomerID='''+CAST(@CustomerID AS NVARCHAR(50))+'''

'


	/* Çağrı isnull(ProductVariation.Stocknumber-ProductVariation.StocknumberBuffer,0) as  Stocknumber, (isnull(ProductVariation.Stocknumber,0)-isnull(ProductVariation.StocknumberBuffer,0) as  Stocknumber, olarak değiştirildi */
			SELECT @SQLURUN += 
		'
				SELECT 
				Cartdetail.CreateDate,
				CustomerAddress.AddressDefinition,
				ProductVariation.Barcode,
				isnull(CartDetail.Active,1) as Active, '
	
						/* Depoya göre sepete ekle */
						if @ParameterAdmin&power(CONVERT(bigint,2),35)=power(CONVERT(bigint,2),35)		
							SELECT @SQLURUN += ' isnull(isnull(stock.Stocknumber,0)-isnull(stock.StocknumberBuffer,0),0) as  Stocknumber, '
						/* Depo Gizleme */
						ELSE IF @ParameterAdmin&POWER(2,22)=POWER(2,22)
							SELECT @SQLURUN += ' tbldepot.Stocknumber, '
						ELSE
							SELECT @SQLURUN += ' isnull(isnull(ProductVariation.Stocknumber,0)-isnull(ProductVariation.StocknumberBuffer,0),0) as  Stocknumber, '


					SELECT @SQLURUN += '
		
				
				Brand.Name as BrandName,
				Brand.Logo as Logo,
				Product.OEM as OEMCode, '
				/* 0 dan farklı ise Discount tablosunda ki iskontoları ekliyor */
				if CAST(@ParameterSoftware AS NVARCHAR)<>0
				SELECT @SQLURUN += 'Discount.Expiry as Expiry,'
				else
				SELECT @SQLURUN += 'NULL as Expiry,'

				SELECT @SQLURUN += '
  			   Currency.CurrencyCode,Currency.CurrencyToken, 
			   CurrencyRetail.CurrencyToken as RetailPriceCurrencyToken,
			   cast(ISNULL(iif(Product.PackageQuantity=0,1,Product.PackageQuantity), 1) as int) AS PackageQuantity,
			   Product.ManufacturerPartNumber,Product.ProductID,null as CategoryPath,
			   Product.ProductHeight*Product.ProductWidth*Product.ProductDepth*CartDetail.Quantity AS DimensionalWeight,
			   isnull(Product.NotUseInstallment,0) as NotUseInstallment,
			   CartDetail.promotionID, CartDetail.IsItCartPromotion,
			   Product.ByDesi,isnull(Product.ShippingCost,0) as ShippingCost,	Price.PriceID, 
			   CartDetail.ExpiryDate,CartDetail.ID as CartID, CartDetail.ProductVariationID,
			   iIF(@TaxFree=1,0,isnull(product.taxratio,0)) as TaxRatio,
			   isnull(Product.ProductDesi,0)*CartDetail.Quantity AS ProductDesi,
			   isnull(PackageLanguagePrice.PackageName,
			   PackageLanguage.PackageName) as PackageName,
			   isnull(ProductVariation.ProductVariationCode,Product.ProductCode) as ProductCode,
			   Product.Field1,
			   Product.Field2,
			   Product.Field4,		
			   Product.ProductWeight,
			   cast(isnull(Product.PackageQuantity,1)*isnull(Product.ProductWeight,0)*CartDetail.Quantity as decimal(18,2)) as ProductWeightTotal,
			   ProductVolume,
			   Product.ProductWidth,
			   Product.ProductHeight,
			   Product.ProductDepth,
			   CartDetail.Quantity,CartDetail.ProductNote,
			   ProductLanguage.ProductShortDescription as ProductShortDescription,
			   ProductLanguage.ProductName,
			   Product.ImageUrl as ProductImageUrl,
			   Productvariation.ProductvariationCode,CartDetail.ParrentProductVariationID,
			'


			 IF @CartID IS NOT NULL AND @CartID!=0 and @CartID!=-1
			BEGIN 
				SELECT @SQLURUN +=' isnull(Cart.CartName,'''') as CartName, '
			END
			BEGIN /* SORGU TÜRÜNE GÖRE FİELDLER AYARLANIYOR */
		if @ParameterSoftware=0
		Begin
		SELECT @SQLURUN +='0 as DiscountID,
								0 as Discount1,0 as Discount2,0 as Discount3,0 as Discount4,0 as Discount5,0 as Discount6,'
		end
		else
		begin
			SELECT @SQLURUN +='
			IIF(' + @DiscountOptionString + '  or (ISNULL(CartDetail.PriceValue,0)>0),0,isnull(Discount.Discount1,0)) as Discount1,
			IIF(' + @DiscountOptionString + '  or (ISNULL(CartDetail.PriceValue,0)>0),0,isnull(Discount.Discount2,0)) as Discount2,
			IIF(' + @DiscountOptionString + '  or (ISNULL(CartDetail.PriceValue,0)>0),0,isnull(Discount.Discount3,0)) as Discount3,
			IIF(' + @DiscountOptionString + '  or (ISNULL(CartDetail.PriceValue,0)>0),0,isnull(Discount.Discount4,0)) as Discount4,
			IIF(' + @DiscountOptionString + '   or (ISNULL(CartDetail.PriceValue,0)>0),0,isnull(Discount.Discount5,0)) as Discount5, '
			/* Çağrı Saygılı için yapıldı. Eğer 1 gelirse Discount6 devreye giriyor. NULL yada sıfır ise Discount 6 0 gidiyor. */
			if @PaymentType=0
			SELECT @SQLURUN +='
			isnull(Discount.Discount6,0) as Discount6, '
			else
			SELECT @SQLURUN +=' 0 as Discount6, '
		end
			SELECT @SQLURUN +='
			IIF('+ @DiscountOptionString + '  or (ISNULL(CartDetail.PriceValue,0)>0),0,@CustomerDiscount '
			if CAST(@ParameterSoftware AS NVARCHAR)<>0
			SELECT @SQLURUN +='+ ISNULL(Discount.AdditionalDiscount,0) '
			
			SELECT @SQLURUN +=') as Discount7, '

			 if CAST(@DiscountOption AS NVARCHAR)<>4
				SELECT @SQLURUN +='
					IIF((ISNULL(CartDetail.PriceValue,0)>0),0,CASE	
					WHEN GETDATE() BETWEEN ISNULL(Price.PriceStartDate, ''01.01.2000'') AND ISNULL(Price.PriceENDDate,''01.01.2033'') THEN
					isnull(cast(ISNULL(Price.PriceRatio,0) as decimal(18,'+CAST(@PriceDecimal AS NVARCHAR(1))+')),0)
					ELSE
					0
					end) as Discount13, '
			else
				SELECT @SQLURUN +='
					IIF((ISNULL(CartDetail.PriceValue,0)>0),0,CASE	
					WHEN GETDATE() BETWEEN ISNULL(Price.PriceStartDate, ''01.01.2000'') AND ISNULL(Price.PriceENDDate,''01.01.2033'') THEN
					isnull(cast(ISNULL(Price.PriceRatio,0) as decimal(18,'+CAST(@PriceDecimal AS NVARCHAR(1))+')),0)
					ELSE
					0
					end) as Discount13, '


			SELECT @SQLURUN +='
			IIF(' + @DiscountOptionString + '  or (ISNULL(CartDetail.PriceValue,0)>0),0,@CustomerGroupDiscount) as Discount14,
			IIF(' + @DiscountOptionString + '  or (ISNULL(CartDetail.PriceValue,0)>0),0,@CustomerExtraDiscount) as Discount12,
			CAST(ISNULL(cartdetail.SpecialDiscount4,0) as DECIMAL(18,'+CAST(@PriceDecimal AS NVARCHAR(1))+')) as SpecialDiscount4,
			CAST(ISNULL(cartdetail.SpecialDiscount5,0) as DECIMAL(18,'+CAST(@PriceDecimal AS NVARCHAR(1))+')) as SpecialDiscount5,
			CAST(ISNULL(cartdetail.SpecialDiscount6,0) as DECIMAL(18,'+CAST(@PriceDecimal AS NVARCHAR(1))+')) as SpecialDiscount6,
			IIF(' + @DiscountOptionString + '  or (ISNULL(CartDetail.PriceValue,0)>0),0,iif(Customer.CustomerRole=1,0,isnull(Company.CustomerDiscount1,0))) as Discount8,
			IIF(' + @DiscountOptionString + '  or (ISNULL(CartDetail.PriceValue,0)>0),0,iif(Customer.CustomerRole=1,0,isnull(Company.CustomerDiscount2,0))) as Discount9,
			IIF(' + @DiscountOptionString + '  or (ISNULL(CartDetail.PriceValue,0)>0),0,iif(Customer.CustomerRole=1,0,
			
			iif(company.ParameterCompany&power(2,9)=power(2,9),0,isnull(Company.CustomerDiscount3,0))
			)) as Discount10,'

			if @ParameterAdmin&power(CONVERT(bigint,2),31)=  power(CONVERT(bigint,2),31)
				SELECT @SQLURUN +=' IIF(' + @DiscountOptionString + '  or (ISNULL(CartDetail.PriceValue,0)>0),0,isnull(CompanyBrand.BrandDiscount1,0)) AS Discount11, '
			else
				SELECT @SQLURUN +=' IIF(' + @DiscountOptionString + '  or (ISNULL(CartDetail.PriceValue,0)>0),0,0) AS Discount11, '


			if @ParameterCustomer&4=4
			BEGIN
				SELECT @SQLURUN +='0 AS Price,'
			END
			ELSE
			BEGIN
			SELECT @SQLURUN +='
			CAST(IIF((ISNULL(CartDetail.PriceValue,0)>0),CartDetail.PriceValue * (IIF(@NoTax = 1, 0, ISNULL(product.taxratio, 0)) + 100) / 100,
			iif(@CurrencyID=0,'+cast(@DefaultCurrencyID as nvarchar(2))+',isnull(Currency.saleprice,0) /@Saleprice) *
			iif(ISNULL(Price.PriceValue,0)<>0 and GETDATE()>= ISNULL(Price.PriceStartDate, ''01.01.2000'') AND GETDATE()<ISNULL(Price.PriceEndDate+1, ''01.01.2033'')'


			if  @DBName='b2bdurlas' or @DBName='b2bdurmuslar'  or @DBName='demo3' 
			set @SQLURUN+= ' and isnull(CompanyBrandProduct.ParameterID,0)&1<>1 and @ParameterCompany&1<>1 '

			SELECT @SQLURUN += ',Price.PriceValue,Price.Price)*
			@CustomerIncreaseRate * (IIF(@NoTax = 1, 0, ISNULL(product.taxratio, 0)) + 100) / 100) '

			if  @PaymentMethodID=1
				 select @SQLURUN+='* ((isnull(Brand.Ratio,0)+100)/100)'
			if  @PaymentMethodID=2
				 select @SQLURUN+='* ((isnull(Brand.TransferRatio,0)+100)/100)'

			 select @SQLURUN+='
			AS DECIMAL(18,'+CAST(@PriceDecimal AS NVARCHAR(1))+'))
			AS Price,
			'
			END

			if @ParameterCustomer&4=4
			BEGIN
				SELECT @SQLURUN +='0 AS PriceNormal,'
			END
			ELSE
			BEGIN

			if @DBName='B2BArtlastik'
			begin
			Select @SQLURUN +=' (Price.RetailPrice'
			end
			else
			begin
			SELECT @SQLURUN +='
			IIF((ISNULL(CartDetail.PriceValue,0)>0),CartDetail.PriceValue,
			Currency.saleprice /isnull(@Saleprice,1) *
			iif(ISNULL(Price.PriceValue,0)<>0 and GETDATE()>= ISNULL(Price.PriceStartDate, ''01.01.2000'') AND GETDATE()<ISNULL(Price.PriceEndDate+1, ''01.01.2033'')'

			if  @DBName='b2bdurlas' or @DBName='b2bdurmuslar'  or @DBName='demo3' 
			set @SQLURUN+= ' and isnull(CompanyBrandProduct.ParameterID,0)&1<>1 and @ParameterCompany&1<>1 '
			SELECT @SQLURUN += ',Price.PriceValue,Price.Price)*
			@CustomerIncreaseRate 
			'
			/*PriceNormal BEGIN*/
			IF @TaxInRatio = 1 and @NoTax=0
				SELECT @SQLURUN +='*(Product.TaxRatio+100)/100 ' 
			/*PriceNormal END*/
			end

			/* if  @PaymentMethodID=1 */
			/* select @SQLURUN+=' * (1-isnull(Brand.Ratio,0)/100) ' */

			SELECT @SQLURUN += '
			)	AS PriceNormal,'
			END

			SELECT @SQLURUN += '
			Price.PriceChangeID, ISNULL(Price.PriceValue *@CustomerIncreaseRate,0) AS PriceValue,
			iIF(isnull(Price.FixedPurchaseCount,1)>1,Price.FixedPurchaseCount,iIF(Product.FixedPurchaseCount=0,1,isnull(Product.FixedPurchaseCount,1))) as FixedPurchaseCount,
			CASE @CurrencyID 
			when 0 then Currency.'+@PriceBy+'
			ELSE @Saleprice
			END AS ExchangePrice,
			CASE @CurrencyID
			when 0 then Currency.CurrencyToken
			ELSE @CurrencyTokenChanged
			END AS CurrencyTokenChanged,
			CASE @CurrencyID
			when 0 then Currency.CurrencyCode
			ELSE @CurrencyCodeChanged
			END AS CurrencyCodeChanged, '
			
			if @ParameterCustomer&4=4
			BEGIN
				SELECT @SQLURUN +='0 AS ActualPrice,'
			END
			ELSE
			BEGIN
			 select @SQLURUN+='
			CAST(iif(ISNULL(Price.Price,0)=0,ISNULL(Price.PriceValue,0),ISNULL(Price.Price,0))*@CustomerIncreaseRate*(iIF(@NoTax=1,0,isnull(product.taxratio,0))+100)/100 '
			
			if  @PaymentMethodID=1
				 select @SQLURUN+=' * ((isnull(Brand.Ratio,0)+100)/100) '
			if  @PaymentMethodID=2
				 select @SQLURUN+=' * ((isnull(Brand.TransferRatio,0)+100)/100) '


			select @SQLURUN+='
			AS DECIMAL(18,6)) 
			AS ActualPrice, '
			END
				select @SQLURUN+='
			isnull(Cartdetail.PaymentType,0) as PaymentType,
			'
				
					
			END

			SELECT @SQLURUN +='	
				StockTypeLanguage.Name AS StockTypeName,ProductLanguage.FriendlyName , Product.CriticStockNumber'	

			/*Sorgu Türüne Göre İlişkiler Belirleniyor.*/
		
		
				 SELECT @SQLURUN +='
						,Price.CustomerGroupID '
						if @ParameterSoftware=0
						 SELECT @SQLURUN +=',0 as CompanyDiscountID,'
						 else
						 SELECT @SQLURUN +=',ISNULL(Discount.CompanyID,0) as CompanyDiscountID,'

						SELECT @SQLURUN +='
						product.CategoryCode1, '
						
						/* if @ParameterOrder&2048=2048 */
						/* SELECT @SQLURUN +='isnull(Product.PackageQuantity,1) as ProductCount,' */
						/* else */
						SELECT @SQLURUN +=' NULL as ProductCount,Cartdetail.UserAccountID,'''+CAST(@ParameterCustomer AS NVARCHAR(50))+''' as ParameterCustomer, '
						/* Maspar UserAccountID ve ParameterCustomer Versi TempTable a eklendi */

						SELECT @SQLURUN +='
						  Customer.FirstName+'' ''+Customer.LastName as CustomerName,
						  UserAccount.Firstname+'' ''+UserAccount.Lastname as UserAccountName,
						   Depot.DepotName ,Depot.DepotID,ProductVariation.VariationValueID1,ProductVariation.VariationValueID2,CartDetail.ID as CartDetailID
						'
		/* Sepet ürünlerini kategoriye göre gurupla */
		if @ParameterOrder&power(2,13)=  POWER(2,13) 
			  select @SQLURUN+=', ProductCategory.CategoryID
			,STUFF(ISNULL((SELECT '', '' + CategoryLanguage.Name  FROM Category with (nolock) INNER JOIN CategoryLanguage with (nolock) ON CategoryLanguage.CategoryID = Category.CategoryID WHERE Category.CategoryID IN (SELECT	*  FROM dbo.SplitCategory(ProductCategory.CategoryID)) and CategoryLanguage.LanguageCode='''+@LanguageCodeS+'''  GROUP BY CategoryLanguage.Name,Category.CategoryID order by Category.CategoryID  FOR xml PATH (''''), TYPE).value(''.'', ''VARCHAR(max)''), ''''), 1, 2, '''') CategoryPaths, 
				  ISNULL((SELECT top 1 CategoryLanguage.NAME FROM Category with (nolock)
			  INNER JOIN CategoryLanguage with (nolock)
				ON CategoryLanguage.CategoryID = Category.CategoryID
			  INNER JOIN ProductCategory x with (nolock)
				ON x.CategoryID = Category.CategoryID
			  WHERE Category.CategoryID IN (SELECT * FROM dbo.SplitCategory(ProductCategory.CategoryID)) and CategoryLanguage.LanguageCode='''+@LanguageCodeS+'''
			  GROUP BY CategoryLanguage.Name  FOR xml PATH (''''), TYPE).value(''.'', ''VARCHAR(max)''), '''') CategoryName '


				 select @SQLURUN+='		INTO #PROVACART
 						from
						Product WITH (NOLOCK) 
						INNER JOIN ProductLanguage with (nolock) ON Product.ProductID = ProductLanguage.ProductID AND ProductLanguage.LanguageCode='''+@LanguageCodeS+''' 
						INNER JOIN StockTypeLanguage with (nolock) ON Product.StockTypeID = StockTypeLanguage.StockTypeID 
						AND StockTypeLanguage.LanguageCode='''+@LanguageCodeS+''' 
						INNER JOIN CartDetail with (nolock) ON CartDetail.ProductID=Product.ProductID 
						INNER JOIN ProductVariation with (nolock) ON ProductVariation.ProductVariationID = CartDetail.ProductVariationID '
				/* Depot Gizleme */
				IF @ParameterAdmin&power(2,22)=  POWER(2,22) 
				BEGIN
						select @SQLURUN+='	
								INNER JOIN (SELECT '
	
						select @SQLURUN+='			
								SUM(isnull(StockNumber,0))-sum(isnull(stocknumberBuffer,0)) AS StockNumber, '
				
						select @SQLURUN+='			
								stock.ProductVariationID FROM Stock with (nolock)
								INNER JOIN depot with (nolock) ON Depot.DepotID=stock.DepotID
								LEFT JOIN CompanyBrand  with (nolock)  ON  Depot.DepotID = CompanyBrand.DepotID and CompanyBrand.CompanyID='''+CAST(@CompanyID AS NVARCHAR(50))+''' '

								IF @UserAccountID IS NULL  or @ParameterAdmin&power(CONVERT(bigint,2),33)=power(CONVERT(bigint,2),33)	
									select @SQLURUN+='	WHERE CompanyBrand.DepotID IS NULL '
								
								select @SQLURUN+='	GROUP BY Stock.ProductVariationID '
								
								select @SQLURUN+='
								) AS tbldepot ON tbldepot.	ProductVariationID=CartDetail.ProductVariationID '
					END
				select @SQLURUN+='	
						LEFT JOIN Brand with (nolock) ON Product.BrandID=Brand.BrandID
						
					 LEFT JOIN Customer with (nolock) ON CartDetail.CustomerID = Customer.CustomerID
					 LEFT OUTER JOIN  Company with (nolock) ON Customer.CompanyID = Company.CompanyID  
					 LEFT OUTER JOIN UserAccount with (nolock) ON CartDetail.UserAccountID=UserAccount.UserAccountID
				 '
				 SELECT @SQLURUN +=' LEFT JOIN  CustomerAddress with (nolock) ON CartDetail.CustomerAddressID=CustomerAddress.CustomerAddressID '

		
				 SELECT @SQLURUN +=' INNER JOIN Price with (nolock) ON CartDetail.PriceID=Price.PriceID '
	

				 SELECT @SQLURUN +='
				  INNER JOIN Currency ON Currency.CurrencyID = iIF(Price.CurrencyID>0,Price.CurrencyID,Product.CurrencyID)
				  LEFT JOIN Currency as CurrencyRetail ON CurrencyRetail.CurrencyID=iIF(Price.RetailPriceCurrencyID > 0, Price.CurrencyID, Product.CurrencyID)
				  LEFT JOIN PackageLanguage with (nolock) on PackageLanguage.PackageID=Product.PackageID AND PackageLanguage.LanguageCode='''+@LanguageCodeS+'''
				  LEFT JOIN PackageLanguage  as PackageLanguagePrice WITH (NOLOCK) on PackageLanguagePrice.PackageID=Price.PackageID AND PackageLanguagePrice.LanguageCode='''+@LanguageCodeS+''' '
	if  @ParameterSoftware<>0
	BEGIN
		IF @DBName='b2beurobump' or @DBName='b2bsaygili' or @DBName='b2barfel'
		BEGIN
			SELECT @SQLURUN+= '  

			LEFT JOIN Discount with (nolock) ON ISNULL(Product.ProductDiscountID, 0) = IIF(ISNULL(Discount.ProductDiscountID2, 0) <> 0, ISNULL(Discount.ProductDiscountID, ISNULL(Product.ProductDiscountID, 0)), ISNULL(Discount.ProductDiscountID, 0))

			AND ISNULL(Product.ProductDiscountID2, 0) = IIF(ISNULL(Discount.ProductDiscountID, 0) <> 0, ISNULL(Discount.ProductDiscountID2, ISNULL(Product.ProductDiscountID2, 0)), ISNULL(Discount.ProductDiscountID2, 0))
			'
						
			SELECT @SQLURUN+= ' 
			AND ISNULL(Discount.CompanyID, 0) = IIF (ISNULL(Discount.CompanyID, 0) <> 0,' + CAST(@CompanyID AS NVARCHAR) + ',ISNULL(Discount.CompanyID, 0))
			AND ISNULL(Discount.CustomerDiscountID, 0) = IIF (ISNULL(Discount.CustomerDiscountID, 0) <> 0,
			IIF(ISNULL(Discount.CompanyID, 0) <> 0,ISNULL(Discount.CustomerDiscountID, 0),	' + CAST(@CustomerDiscountID AS NVARCHAR) + ')
		,ISNULL(Discount.CustomerDiscountID, 0))
			'
			
			/* SELECT @SQLSIMULASYON+= ' */
			/* (ISNULL(Discount.CompanyID,0) = ' + CAST(@CompanyID AS NVARCHAR) + '	or */
			/* Discount.CustomerDiscountID= ' + CAST(@CustomerDiscountID AS NVARCHAR) + ') */
			/* ' */
		END
			ELSE
				BEGIN
					SELECT @SQLURUN+= '  
					LEFT JOIN    Discount with (nolock) ON Product.ProductDiscountID= Discount.ProductDiscountID '

					IF @ParameterSoftware in (1,4)
					SELECT @SQLURUN+= '   and Discount.CustomerDiscountID=' + CAST(@CustomerDiscountID AS NVARCHAR)
					IF @ParameterSoftware in (2 ,3)
					SELECT @SQLURUN+= '   and Discount.CompanyID=' + CAST(@CompanyID AS NVARCHAR)
				END
	END

				    SELECT @SQLURUN +='
				  LEFT OUTER JOIN Champaign ON Customer.CustomerChampaignID = Champaign.CustomerChampaignID AND Product.ProductChampaignID = Champaign.ProductChampaignID '
				  /* Sepet ürünlerini kategoriye göre gurupla */
					 if @ParameterOrder&power(2,13)=  POWER(2,13) 
							 SELECT @SQLURUN +='
							 left join Category with (nolock) on Category.Code=Product.CategoryCode1 
							 LEFT JOIN ProductCategory with (nolock)
				  ON Product.ProductID = ProductCategory.ProductID
				  AND ProductCategory.categoryID = Category.CategoryID '
 		


				 IF @CartID IS NOT NULL AND @CartID!=0 and @CartID!=-1
				 SET @SQLURUN+= ' INNER JOIN Cart with (nolock) on Cart.ID=CartDetail.CartID '
	
			/* Ürün Gizleme */
			if @ParameterAdmin&power(2,20)=  POWER(2,20) or  @DBName='b2bdurlas' or @DBName='b2bdurmuslar'  or @DBName='demo3' 
				Begin
					SELECT @SQLURUN += ' Left join CompanyBrand as CompanyBrandProduct with (nolock) on Product.ProductID=CompanyBrandProduct.ProductID AND CompanyBrandProduct.CompanyID = ' + CAST(@CompanyID AS NVARCHAR)   
				End

			/* Marka Gizleme */
			if @ParameterAdmin&power(2,19)=  POWER(2,19) or @ParameterAdmin&power(CONVERT(bigint,2),31)=power(CONVERT(bigint,2),31)
				Begin
					SELECT @SQLURUN += ' Left join CompanyBrand with (nolock) on Product.BrandID=CompanyBrand.BrandID AND CompanyBrand.CompanyID = ' + CAST(@CompanyID AS NVARCHAR) 
				End
			 
				SELECT @SQLURUN += 'left join Depot with (nolock) on Depot.DepotID=CartDetail.DepotID '
				/*Depoya göre sepete ekleme*/
				if @ParameterAdmin&power(CONVERT(bigint,2),35)=power(CONVERT(bigint,2),35)		
				SELECT @SQLURUN += 'left join Stock with (nolock) on Stock.ProductID=CartDetail.ProductID and Stock.DepotID=CartDetail.DepotID '

		SET @SQLURUN+=' WHERE Product.Deleted=0 and Product.Active=1'
			/*MASPAR, Eğer Customer Admin ise Tüm carilerin sepetini görecek. Bu nedenle CompanyID ile select yapılıyor. Değil ise CustomerID
			Tüm sepeti görür*/
			if @ParameterCustomer=POWER(2,8)
				begin
					SET @SQLURUN+='AND CartDetail.CompanyID='''+CAST(@CompanyID AS NVARCHAR(50))+''' '
				end
				else
				begin
					SET @SQLURUN+=' AND CartDetail.CustomerID='''+CAST(@CustomerID AS NVARCHAR(50))+'''
				'
				/*MASPAR Cartdetail de UseraccountID filtresi koydum. Eğer Temsilci CartAdmin olmayan bir kullanıcı ile giriyorsa kendi eklediği ürünleri görebiliyor. CartAdmin kullanıcı ile girer ise tüm sepeti görebilecek. Müşteri temsilcisi değil ise ve CartAdmin değil ise sadece kendi eklediği ürünleri görebiliyor.*/
					if (@DBName='b2bmaspar' or @DBName='demo3') and not @UserAccountID is null
						SET @SQLURUN+=' and CartDetail.UserAccountID='''+CAST(@UserAccountID AS NVARCHAR(50))+''' '
				end

			IF @CartID IS NOT NULL AND @CartID<>0
				SET @SQLURUN+= ' AND CartDetail.CartID='+CAST(@CartID AS NVARCHAR(50))+''
			ELSE

			SET @SQLURUN+=' AND isnull(CartDetail.CartID,0)=0 '
			IF (ISNULL(@CartTime,0)=1)
			SET @SQLURUN+=' AND CartDetail.ExpiryDate > GETDATE() '
		
			Set @SQLURUN+=' and isnull(Cartdetail.OrderID,0)=0 '


			SELECT @SQLURUN += 
			'	
			DELETE #PROVACART FROM #PROVACART   LEFT OUTER JOIN
			(
			SELECT 
			MAX(CompanyDiscountID) AS RowId
			FROM #PROVACART
			) AS KeepRows ON #PROVACART.CompanyDiscountID = KeepRows.RowId
			WHERE KeepRows.RowId IS NULL; '
			select @SQLURUN+='
			 SELECT Price,VariationCode1,VariationCode2,VariationDescription1,VariationDescription2,AddressDefinition,FriendlyName,CriticStockNumber,Barcode,Active,StockNumber,OptionPrice,BrandName,Logo,OEMCode,Expiry,Discount1,Discount2,Discount3,Discount4,Discount5,Discount6,Discount7,Discount8,Discount9,Discount10,Discount11,Discount12,Discount13,Discount14,SpecialDiscount4,SpecialDiscount5,SpecialDiscount6,CurrencyCode,CurrencyToken,RetailPriceCurrencyToken,PackageQuantity,FixedPurchaseCount,ManufacturerPartNumber,#PROVACART.ProductID,CategoryPath,DimensionalWeight,NotUseInstallment,promotionID,IsItCartPromotion,ByDesi,ShippingCost,PriceID,ExpiryDate,CartID,ProductVariationID,TaxRatio,ProductDesi,PackageName,ProductCode,ProductWeight,ProductVolume,ProductWidth,ProductHeight,ProductDepth,Quantity,ProductCount,ProductNote,PriceChangeID,ProductShortDescription,ProductName + '' '' + isnull(VariationDescription1,'''') + '' '' + isnull(VariationDescription2,'''') as ProductName , 
			 
			   iif((SELECT TOP 1
    ImageUrl
  FROM ProductImages WITH (NOLOCK)
  WHERE ISNULL(VariationValueID, 0) = ISNULL(tbl1.VariationvalueID, 0)
  AND ProductID = #PROVACART.ProductID
  ORDER BY SortNo)
  IS NULL, #PROVACART.ProductImageUrl, (SELECT TOP 1
    ImageUrl
  FROM ProductImages WITH (NOLOCK)
  WHERE ISNULL(VariationValueID, 0) = ISNULL(tbl1.VariationvalueID, 0)
  AND ProductID = #PROVACART.ProductID
  ORDER BY SortNo)
  ) AS ImageUrl,
			 
			 ProductvariationCode,ParrentProductVariationID,ExchangePrice,CurrencyTokenChanged,CurrencyCodeChanged,PriceValue,
			 
			 Cast (ActualPrice '
			 
			 /*if  @PaymentMethodID=1
				select @SQLURUN+=' * (1-isnull(BrandRatio,0)/100) '*/
			  select @SQLURUN+='
			 as DECIMAL(18,'+CAST(@PriceDecimal AS NVARCHAR(1))+')) as ActualPrice, '

			 select @SQLURUN+='
			 cast(PriceNormal*iIF(Discount1>0 or Discount2>0 or Discount3>0 or Discount4>0 or Discount5>0 or Discount6>0 or Discount12>0 or Discount13>0 or Discount14>0,1,@CustomerIncreaseRate ) '

			  /*if  @PaymentMethodID=1
				 select @SQLURUN+=' * (1-isnull(BrandRatio,0)/100) '*/

			select @SQLURUN+='
			 AS DECIMAL(18,'+CAST(@PriceDecimal AS NVARCHAR(1))+')) as PriceNormal , 

			 cast(isnull(FixedPurchaseCount*Quantity*PriceNormal*@CustomerIncreaseRate,0) '

			 /*if  @PaymentMethodID=1
				select @SQLURUN+=' * (1-isnull(BrandRatio,0)/100) '*/

			  select @SQLURUN+='
			 AS DECIMAL(36,'+CAST(@PriceDecimal AS NVARCHAR(1))+')) as GeneralTotal,


			 Cast (FixedPurchaseCount* Price * (1 - Discount1 / 100) * (1 - Discount2 / 100) * (1 - Discount3 / 100) * (1 - Discount4 / 100) * (1 - Discount5 / 100) * (1 - Discount6 / 100) * (1 - Discount7 / 100) * (1 - Discount8 / 100) * (1 - Discount9 / 100) * (1 - Discount10 / 100) * (1 - Discount11 / 100) * (1 - Discount12 / 100) * (1 - Discount13 / 100) * (1 - Discount14 / 100) * (1 - SpecialDiscount4 / 100) * (1 - SpecialDiscount5 / 100) * (1 - SpecialDiscount6 / 100) '

			/*if  @PaymentMethodID=1
				select @SQLURUN+=' * (1-isnull(BrandRatio,0)/100) '*/

			  select @SQLURUN+='
			 as DECIMAL(36,'+CAST(@PriceDecimal AS NVARCHAR(1))+')) as UnitPrice ,
			 StockTypeName, '

		
			select @SQLURUN+=' cast(FixedPurchaseCount*Quantity*Price * (1 - Discount1 / 100) * (1 - Discount2 / 100) * (1 - Discount3 / 100) * (1 - Discount4 / 100) * (1 - Discount5 / 100) * (1 - Discount6 / 100) * (1 - Discount7 / 100) * (1 - Discount8 / 100) * (1 - Discount9 / 100) * (1 - Discount10 / 100) * (1 - Discount11 / 100) * (1 - Discount12 / 100) * (1 - Discount13 / 100) * (1 - Discount14 / 100)* (1 - SpecialDiscount4 / 100) * (1 - SpecialDiscount5 / 100) * (1 - SpecialDiscount6 / 100) /((iIF(@NoTax=1,0,TaxRatio)+100)/100)'
			/*if  @PaymentMethodID=1
			 select @SQLURUN+=' * (1-isnull(BrandRatio,0)/100) '*/
			
			 select @SQLURUN+='
			AS DECIMAL(36,'+CAST(@PriceDecimal AS NVARCHAR(1))+')) as SubTotalPrice,
			
			 cast(FixedPurchaseCount*Quantity*Price * (1 - Discount1 / 100) * (1 - Discount2 / 100) * (1 - Discount3 / 100) * (1 - Discount4 / 100) * (1 - Discount5 / 100) * (1 - Discount6 / 100) * (1 - Discount7 / 100) * (1 - Discount8 / 100) * (1 - Discount9 / 100) * (1 - Discount10 / 100) * (1 - Discount11 / 100) * (1 - Discount12 / 100) * (1 - Discount13 / 100) * (1 - Discount14 / 100)* (1 - SpecialDiscount4 / 100) * (1 - SpecialDiscount5 / 100) * (1 - SpecialDiscount6 / 100) /((iIF(@NoTax=1,0,TaxRatio)+100)/100)*(TaxRatio)/100 '
			 /*if  @PaymentMethodID=1
				select @SQLURUN+=' * (1-isnull(BrandRatio,0)/100) '*/

			 select @SQLURUN+='
			 AS DECIMAL(36,'+CAST(@PriceDecimal AS NVARCHAR(1))+')) as SubTaxPrice ,
			 
			 cast(FixedPurchaseCount*Quantity*ActualPrice/((iIF(@NoTax=1,0,TaxRatio)+100)/100)*(TaxRatio)/100 AS DECIMAL(36,'+CAST(@PriceDecimal AS NVARCHAR(1))+')) as SubActualTaxPrice,Field1,Field2,Field4,PaymentType,CustomerName,UserAccountName,DepotName,DepotID,UserAccountID,ParameterCustomer  '
			
	
			 /*MASPAR UserAccountID Sepet sayfasında gönderildi. İsmail Bey burada ki bilgiye göre Info hargi gösterecek.
			 MASPAR CartAdmin verisi sepet sayfasında gönderildi. Burada ki veriye göre Sipariş Ver Butonu aktif-pasif olacak.
			 Power (2,13) Johnfrank için yapıldı. Kategori bazlı sepet gösteriyor*/
			   if @ParameterOrder&power(2,13)=  POWER(2,13) 
			   select @SQLURUN+='	
			  ,isnull(#PROVACART.CategoryID,0) as CategoryID,
			  isnull(#PROVACART.CategoryPaths,'''') as CategoryPaths,
			  isnull(#PROVACART.CategoryName,'''') as CategoryName'

			   select @SQLURUN+='		
			 FROM #PROVACART  
			 LEFT JOIN (SELECT VariationCode as VariationCode1 ,variationvaluelanguage.Name as VariationDescription1,Variationvalue.VariationValueID from variationvalue with (nolock)
						INNER JOIN variationvaluelanguage with (nolock) on Variationvalue.VariationValueID=variationvaluelanguage.VariationValueID AND languagecode='''+CAST(@LanguageCodeS AS NVARCHAR(10))+''' 	)as tbl1 on tbl1.VariationvalueID=#PROVACART.VariationValueID1 
						LEFT JOIN (SELECT VariationCode as VariationCode2,variationvaluelanguage.Name as VariationDescription2,Variationvalue.VariationValueID from variationvalue with (nolock)
						INNER JOIN variationvaluelanguage with (nolock) on Variationvalue.VariationValueID=variationvaluelanguage.VariationValueID AND languagecode='''+CAST(@LanguageCodeS AS NVARCHAR(10))+''' 
						)as tbl2 on tbl2.VariationvalueID=#PROVACART.VariationValueID2
			 
			 '
			 SELECT @SQLURUN +='	  LEFT JOIN 
		 				(

		 				/*MASPAR CarDetail.CustomerID yerine CompanyID ile join yaptım.*/ 

		 					SELECT Sum(price) as OptionPrice,CartDetail.ID,CartDetail.ProductID From ProductOption with (nolock)
		 					LEFT JOIN CartDetail with (nolock) ON ProductOption.ProductID=CartDetail.ProductID AND CartDetail.CompanyID='''+CAST(isnull(@CompanyID,0) AS NVARCHAR(50))+'''
		 					Where ProductOption.VariationValueID in (
		 					SELECT ID From fnSplitter((CartDetail.ProductOptionIDS)))
		 					group by CartDetail.ProductID ,CartDetail.ID
		 				) as tbloption ON tbloption.ID=#PROVACART.CartDetailID
		 			'
			 /*Sepet ürünlerini Kategorilere göre grupla*/
			  if @ParameterOrder&power(2,13)=  POWER(2,13) 
			    select @SQLURUN+='	
			 ORDER BY CategoryPaths '
			else
			  select @SQLURUN+='	order by #PROVACART.CreateDate '
 if @ParameterOrder&power(2,13)=  POWER(2,13) 
 BEGIN
		select @SQLURUN+='
			select ExchangePrice,CurrencyTokenChanged, '
			/*-Sepet ürünlerini Kategorilere göre grupla*/
		   if @ParameterOrder&power(2,13)=  POWER(2,13)  
		    select @SQLURUN+='	
			  #PROVACART.CategoryID,
  #PROVACART.CategoryPaths as Name, '
	    select @SQLURUN+='	
  sum(  CAST(FixedPurchaseCount * Quantity * Price * (1 - Discount1 / 100) * (1 - Discount2 / 100) * (1 - Discount3 / 100) * (1 - Discount4 / 100) * (1 - Discount5 / 100) * (1 - Discount6 / 100) * (1 - Discount7 / 100) * (1 - Discount8 / 100) * (1 - Discount9 / 100) * (1 - Discount10 / 100) * (1 - Discount11 / 100) * (1 - Discount12 / 100) * (1 - Discount13 / 100) * (1 - Discount14 / 100) * (1 - SpecialDiscount4 / 100) * (1 - SpecialDiscount5 / 100) * (1 - SpecialDiscount6 / 100) / ((iIF(@NoTax = 1, 0, TaxRatio) + 100) / 100)'

  select @SQLURUN+=' 
  AS decimal(36, 2))+CAST(FixedPurchaseCount * Quantity * Price * (1 - Discount1 / 100) * (1 - Discount2 / 100) * (1 - Discount3 / 100) * (1 - Discount4 / 100) * (1 - Discount5 / 100) * (1 - Discount6 / 100) * (1 - Discount7 / 100) * (1 - Discount8 / 100) * (1 - Discount9 / 100) * (1 - Discount10 / 100) * (1 - Discount11 / 100) * (1 - Discount12 / 100) * (1 - Discount13 / 100) * (1 - Discount14 / 100) * (1 - SpecialDiscount4 / 100) * (1 - SpecialDiscount5 / 100) * (1 - SpecialDiscount6 / 100) / ((iIF(@NoTax = 1, 0, TaxRatio) + 100) / 100) * (TaxRatio) / 100 '
  


   select @SQLURUN+='
  AS decimal(36, 2))) AS GeneralTotal,

sum(#PROVACART.Quantity) as Quantity 
FROM #PROVACART
 group by  ExchangePrice,CurrencyTokenChanged '
 /*Sepet ürünlerini Kategorilere göre grupla*/
   if @ParameterOrder&power(2,13)=  POWER(2,13) 
 	select @SQLURUN+=',#PROVACART.CategoryID,#PROVACART.CategoryPaths,#PROVACART.CategoryCode1
			'
END
	select @SQLURUN+=' IF OBJECT_ID(''tempdb..#PROVACART'') IS NOT NULL DROP TABLE #PROVACART '
	
	exec (@SQLURUN)
	/* select (@SQLURUN) */

	END










GO
